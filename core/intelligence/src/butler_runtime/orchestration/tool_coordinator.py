"""Tool proposals (P5.6, ADR-0017). The runtime never executes a tool: each model tool call is
handed to Butler for Mac (host.tool.propose), which runs the ToolRegistry gate → SafeValidator →
approval UI (for writes) → ActionRunner and returns a status. The outcome goes back to the model
as a tool result so it can finish its answer ("waiting for your approval", the search results, …).
"""

from __future__ import annotations

import json
from collections.abc import Awaitable, Callable

from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.messages import Message, ModelResponse, TextPart, ToolCallPart, ToolCallProposal, ToolResultPart
from butler_runtime.api.methods import ToolProposeResult
from butler_runtime.diagnostics import log

ToolPropose = Callable[[ToolCallProposal], Awaitable[ToolProposeResult]]

MAX_TOOL_ROUNDS = 4
MAX_RESULT_CHARS = 20_000


def _result_text(status: str, output: object | None, reason: str | None = None) -> str:
    payload: dict[str, object] = {"status": status}
    if output is not None:
        payload["output"] = output
    if reason is not None:
        payload["reason"] = reason
    if status == "awaiting_approval":
        payload["note"] = "Butler asked the person to approve this. Tell them it is waiting for their approval."
    text = json.dumps(payload, separators=(",", ":"), ensure_ascii=False)
    return text if len(text) <= MAX_RESULT_CHARS else json.dumps({"status": status, "note": "output truncated"})


async def resolve_round(response: ModelResponse, propose: ToolPropose | None) -> tuple[Message, Message]:
    """Returns the assistant turn (text + tool calls) and the user turn carrying every tool result."""
    parts: list[TextPart | ToolCallPart] = []
    if response.content:
        parts.append(TextPart(text=response.content))
    parts.extend(ToolCallPart(id=c.id, name=c.name, arguments=c.arguments) for c in response.tool_calls)
    results: list[ToolResultPart] = []
    for call in response.tool_calls:
        if propose is None:
            text, is_error = _result_text("denied", None, "tools are not available in this session"), True
        else:
            try:
                outcome = await propose(call)
                text, is_error = _result_text(outcome.status, outcome.output), outcome.status == "denied"
            except RuntimeFault as fault:
                text, is_error = _result_text("denied", None, fault.code.value), True
        log("tool_proposal", reason="error" if is_error else "ok")
        results.append(ToolResultPart(tool_call_id=call.id, content=text, is_error=is_error))
    return Message(role="assistant", content=tuple(parts)), Message(role="user", content=tuple(results))
