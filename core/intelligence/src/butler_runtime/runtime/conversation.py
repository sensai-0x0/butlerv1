"""Conversation budgeting (P4.1). Butler for Mac owns the history and sends it on every call;
the runtime is stateless and only trims what it sends so the call fits the model's window.

Trimming drops the oldest whole turns, never splits a tool call from its result, always keeps
the newest user turn, and always starts the kept history with a plain user turn.
"""

from __future__ import annotations

from butler_runtime.api.messages import Message, ModelRequest, TextPart, ToolCallPart, ToolResultPart

CHARS_PER_TOKEN = 4  # conservative estimate; providers count exactly, we only need headroom
DEFAULT_CONTEXT_TOKENS = 200_000
MAX_HISTORY_TOKENS = 150_000  # cost guard even when the model's window is larger
OVERHEAD_TOKENS = 512


def estimate_tokens(message: Message) -> int:
    chars = 0
    for part in message.content:
        if isinstance(part, TextPart):
            chars += len(part.text)
        elif isinstance(part, ToolResultPart):
            chars += len(part.content)
        elif isinstance(part, ToolCallPart):
            chars += len(part.name) + len(str(part.arguments))
    return chars // CHARS_PER_TOKEN + 8


def _is_turn_start(message: Message) -> bool:
    return message.role == "user" and not any(isinstance(p, ToolResultPart) for p in message.content)


def fit_to_budget(request: ModelRequest, *, context_window: int | None, max_output_tokens: int) -> ModelRequest:
    window = min(context_window or DEFAULT_CONTEXT_TOKENS, MAX_HISTORY_TOKENS + max_output_tokens)
    budget = window - max_output_tokens - OVERHEAD_TOKENS - len(request.instructions or "") // CHARS_PER_TOKEN
    messages = request.messages
    starts = [i for i, m in enumerate(messages) if _is_turn_start(m)]
    if not starts:
        return request
    suffix = [0] * (len(messages) + 1)
    for index in range(len(messages) - 1, -1, -1):
        suffix[index] = suffix[index + 1] + estimate_tokens(messages[index])
    # Longest suffix that starts at a plain user turn and fits; the newest turn is always kept.
    chosen = next((start for start in starts if suffix[start] <= budget), starts[-1])
    if chosen == 0:
        return request
    return request.model_copy(update={"messages": messages[chosen:]})
