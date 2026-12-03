"""LangSmith trace sink. Imported only when tracing is configured; the SDK is an optional extra.

The tracing key is fetched once from Butler for Mac (host.credentials.get → the active credential
store: macOS Keychain in deployment, dotenv in development), held in memory for the life of the
process, and never written anywhere. Every call is guarded: a tracing failure is logged by class
name and never affects a model call.
"""

from __future__ import annotations

import asyncio
import os
import uuid
from collections.abc import Callable
from datetime import datetime
from typing import Any

from butler_runtime import __version__
from butler_runtime.diagnostics import log
from butler_runtime.observability.tracing import CREDENTIAL_NAME, LangSmithSettings
from butler_runtime.providers.base import CredentialSupplier

FLUSH_TIMEOUT_S = 5.0
ClientFactory = Callable[[LangSmithSettings, str], Any]


def _pin_revision_id() -> None:
    # Without this the SDK shells out to `git describe` for a revision id; the runtime never spawns
    # processes, and the tag names of whatever checkout it runs from are not the trace's business.
    os.environ.setdefault("LANGSMITH_REVISION_ID", f"butler-runtime-{__version__}")


def build_client(settings: LangSmithSettings, secret: str, *, session: Any = None) -> Any:
    _pin_revision_id()
    from langsmith import Client

    options: dict[str, Any] = {
        "api_url": settings.endpoint,
        "api_key": secret,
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
    def __init__(self, settings: LangSmithSettings, *, client_factory: ClientFactory | None = None,
                 session: Any = None) -> None:
        self.include_content = settings.include_content
        self._settings = settings
        self._factory: ClientFactory = client_factory or (lambda s, key: build_client(s, key, session=session))
        self._credentials: CredentialSupplier | None = None
        self._client: Any = None
        self._unavailable = False
        self._lock = asyncio.Lock()

    def attach_credentials(self, credentials: CredentialSupplier) -> None:
        """Bind the supplier once the host channel exists (the runtime's HostClient.credentials)."""
        self._credentials = credentials

    async def prepare(self) -> bool:
        if self._client is not None:
            return True
        if self._unavailable or self._credentials is None:
            return False
        async with self._lock:
            if self._client is None and not self._unavailable:
                try:
                    secret = await self._credentials(CREDENTIAL_NAME)
                    self._client = self._factory(self._settings, secret)
                except Exception as exc:  # never retry-storm the host; tracing stays off for this process
                    self._unavailable = True
                    log("tracing_error", error_class=type(exc).__name__, reason="credentials")
        return self._client is not None

    def start_llm_span(self, *, name: str, inputs: dict[str, Any], metadata: dict[str, Any],
                       tags: list[str], start_time: datetime | None = None) -> _LangSmithSpan | _NoSpan:
        if self._client is None:
            return _NoSpan()
        try:
            from langsmith.run_trees import RunTree

            run_id = uuid.uuid4()
            try:
                trace_id = uuid.UUID(str(metadata["tx_id"]))
            except (KeyError, TypeError, ValueError):
                trace_id = run_id
            extra_fields: dict[str, Any] = {"start_time": start_time} if start_time is not None else {}
            run = RunTree(
                **extra_fields,
                id=run_id,
                trace_id=trace_id,
                name=name,
                run_type="llm",
                inputs=inputs,
                project_name=self._settings.project,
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
        if self._client is None:
            return
        try:
            self._client.flush(timeout=FLUSH_TIMEOUT_S)
        except Exception as exc:
            log("tracing_error", error_class=type(exc).__name__, reason="flush")
