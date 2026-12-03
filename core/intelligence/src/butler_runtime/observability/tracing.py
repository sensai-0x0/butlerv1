"""Provider-neutral tracing seam: settings, redaction, and the sink/span protocol.

Tracing sends data to a third party (LangSmith), so it is dev-only, off by default, and
shape-only by default: prompts, completions, tool arguments, and context never leave the
runtime unless the developer passes --langsmith-include-content (ADR-0018). The tracing key
is never embedded in the runtime: it asks Butler for Mac over host.credentials.get, which reads
it from the active credential store (dotenv in development, macOS Keychain in deployment).
"""

from __future__ import annotations

import re
import uuid
from collections import Counter
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Protocol
from urllib.parse import urlparse

from butler_runtime.api.messages import ModelRequest, ModelResponse

DEFAULT_ENDPOINT = "https://api.smith.langchain.com"
CREDENTIAL_NAME = "langsmith"  # host.credentials.get provider name for the tracing key
_PROJECT_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$")


@dataclass(frozen=True)
class LangSmithSettings:
    project: str
    endpoint: str = DEFAULT_ENDPOINT
    workspace_id: str | None = None
    include_content: bool = False

    def __post_init__(self) -> None:
        if not _PROJECT_RE.match(self.project):
            raise ValueError("LangSmith project must be 1-100 chars of letters, digits, '.', '_' or '-'")
        parsed = urlparse(self.endpoint)
        if parsed.scheme != "https" or not parsed.hostname or parsed.query or parsed.fragment:
            raise ValueError("LangSmith endpoint must be an https URL without query or fragment")
        if self.workspace_id is not None:
            try:
                uuid.UUID(self.workspace_id)
            except ValueError as exc:
                raise ValueError("LangSmith workspace id must be a UUID") from exc

    @classmethod
    def create(cls, project: str, *, endpoint: str | None = None, workspace_id: str | None = None,
               include_content: bool = False) -> LangSmithSettings:
        return cls(project=project, endpoint=(endpoint or DEFAULT_ENDPOINT).rstrip("/"),
                   workspace_id=workspace_id, include_content=include_content)


class TraceSpan(Protocol):
    def end(self, *, outputs: dict[str, Any] | None = None, error: str | None = None,
            metadata: dict[str, Any] | None = None) -> None: ...


class TraceSink(Protocol):
    include_content: bool

    async def prepare(self) -> bool:
        """Make the sink ready (e.g. fetch its key). False means: skip tracing for this call."""
        ...

    def start_llm_span(self, *, name: str, inputs: dict[str, Any], metadata: dict[str, Any],
                       tags: list[str], start_time: datetime | None = None) -> TraceSpan: ...

    def flush(self) -> None: ...


# --- redaction --------------------------------------------------------------------------------


def request_inputs(request: ModelRequest, *, include_content: bool) -> dict[str, Any]:
    """Shape-only by default: counts and Butler's own tool names, never text or arguments."""
    if include_content:
        return request.to_wire()
    parts = Counter(part.type for message in request.messages for part in message.content)
    return {
        "messages": len(request.messages),
        "roles": [m.role for m in request.messages],
        "content_parts": dict(sorted(parts.items())),
        "has_instructions": request.instructions is not None,
        "tools": sorted(t.name for t in request.tools or ()),
        "structured": request.response_schema is not None,
        "max_output_tokens": request.max_output_tokens,
    }


def response_outputs(response: ModelResponse, *, include_content: bool) -> dict[str, Any]:
    usage = response.usage
    shaped: dict[str, Any] = {
        "finish_reason": response.finish_reason,
        "tool_calls": [c.name for c in response.tool_calls],
        "has_content": response.content is not None,
        "content_chars": len(response.content or ""),
        "structured": response.structured_output is not None,
        # LangSmith reads token usage from outputs.usage_metadata on llm runs.
        "usage_metadata": {
            "input_tokens": usage.input_tokens,
            "output_tokens": usage.output_tokens,
            "total_tokens": usage.input_tokens + usage.output_tokens,
        },
    }
    if include_content:
        shaped["response"] = response.to_wire()
    return shaped
