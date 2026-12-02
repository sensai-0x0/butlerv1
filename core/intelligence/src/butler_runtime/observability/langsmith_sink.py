"""LangSmith trace sink. Imported only when tracing is configured; the SDK is an optional extra.

Every call is guarded: a tracing failure is logged by class name and never affects a model call.
"""

from __future__ import annotations

import os
from typing import Any

from butler_runtime import __version__
from butler_runtime.diagnostics import log
from butler_runtime.observability.tracing import LangSmithSettings

FLUSH_TIMEOUT_S = 5.0


def _pin_revision_id() -> None:
    # Without this the SDK shells out to `git describe` for a revision id; the runtime never spawns
    # processes, and the tag names of whatever checkout it runs from are not the trace's business.
    os.environ.setdefault("LANGSMITH_REVISION_ID", f"butler-runtime-{__version__}")


def build_client(settings: LangSmithSettings, *, session: Any = None) -> Any:
    _pin_revision_id()
    from langsmith import Client

    options: dict[str, Any] = {
        "api_url": settings.endpoint,
        "api_key": settings.credential,
        "auto_batch_tracing": True,  # uploads happen on the SDK's background thread
        "info": {},  # skip the /info round trip at start-up
    }
    if settings.workspace_id is not None:
        options["workspace_id"] = settings.workspace_id
    if session is not None:
        options["session"] = session
    return Client(**options)


class _LangSmithSpan:
    def __init__(self, run: Any) -> None:
        self._run = run
        self._ended = False

    def end(self, *, outputs: dict[str, Any] | None = None, error: str | None = None,
            metadata: dict[str, Any] | None = None) -> None:
        if self._ended:
            return
        self._ended = True
        try:
            self._run.end(outputs=outputs, error=error, metadata=metadata)
            self._run.patch()
        except Exception as exc:
            log("tracing_error", error_class=type(exc).__name__, reason="end")


class _NoSpan:
    def end(self, **_: Any) -> None:
        return None


class LangSmithSink:
    def __init__(self, settings: LangSmithSettings, client: Any) -> None:
        self.include_content = settings.include_content
        self._project = settings.project
        self._client = client

    @classmethod
    def from_settings(cls, settings: LangSmithSettings, *, session: Any = None) -> LangSmithSink:
        return cls(settings, build_client(settings, session=session))

    def start_llm_span(self, *, name: str, inputs: dict[str, Any], metadata: dict[str, Any],
                       tags: list[str]) -> _LangSmithSpan | _NoSpan:
        try:
            from langsmith.run_trees import RunTree

            run = RunTree(
                name=name,
                run_type="llm",
                inputs=inputs,
                project_name=self._project,
                client=self._client,
                extra={"metadata": metadata},
                tags=tags,
            )
            run.post()
            return _LangSmithSpan(run)
        except Exception as exc:
            log("tracing_error", error_class=type(exc).__name__, reason="start")
            return _NoSpan()

    def flush(self) -> None:
        try:
            self._client.flush(timeout=FLUSH_TIMEOUT_S)
        except Exception as exc:
            log("tracing_error", error_class=type(exc).__name__, reason="flush")
