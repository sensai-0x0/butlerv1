"""Deterministic task-complexity classification for model selection.

No model call is spent on routing: signals come from the request itself (task family, size,
tools, structure, conversation depth, intent words) or an explicit caller hint. Every decision
carries its reasons so it can be traced and evaluated.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum

from butler_runtime.api.messages import ModelRequest, TextPart, ToolCallPart, ToolResultPart


class Tier(StrEnum):
    FAST = "fast"  # summaries, short rewrites, quick answers: Haiku / Gemini Flash
    STANDARD = "standard"  # extraction, drafting, ordinary chat: Opus at medium effort
    DEEP = "deep"  # planning, analysis, long or tool-heavy work: Opus at high effort


# Task families named by the profile prefix (e.g. "summarize.fast" → "summarize").
FAMILY_TIERS: dict[str, Tier] = {
    "summarize": Tier.FAST,
    "reflect": Tier.FAST,
    "classify": Tier.FAST,
    "rewrite": Tier.FAST,
    "extract": Tier.STANDARD,
    "draft": Tier.STANDARD,
    "critique": Tier.STANDARD,
    "plan": Tier.DEEP,
    "reason": Tier.DEEP,
}

# Thresholds (pilot defaults, tunable like the rest of Butler's constants).
FAST_MAX_INPUT_CHARS = 4_000
FAST_MAX_PROMPT_CHARS = 600
DEEP_MIN_INPUT_CHARS = 60_000
DEEP_MIN_MESSAGES = 24
DEEP_MIN_TOOL_ROUNDS = 3
DEEP_MIN_PROMPT_CHARS_FOR_INTENT = 300

_FAST_INTENT = re.compile(r"\b(summari[sz]e|tl;?dr|shorten|rephrase|rewrite|translate|fix (the )?(typo|grammar)|"
                          r"what time|define|spell)\b", re.IGNORECASE)
# Writing or explaining work stays on the standard tier even when the request is short.
_STANDARD_INTENT = re.compile(r"\b(draft|write|compose|email|explain|review|outline|create|reply|respond)\b",
                              re.IGNORECASE)
_DEEP_INTENT = re.compile(r"\b(plan|strategy|architect\w*|design|analy[sz]\w*|compare|trade-?offs?|debug|"
                          r"root cause|prove|step[- ]by[- ]step|evaluate|investigate|reason)\b", re.IGNORECASE)


@dataclass(frozen=True)
class Signals:
    family: str
    input_chars: int
    prompt_chars: int
    messages: int
    tools_offered: int
    tool_rounds: int
    structured: bool
    last_user_text: str


@dataclass(frozen=True)
class Decision:
    tier: Tier
    reasons: tuple[str, ...]


def signals(request: ModelRequest) -> Signals:
    chars = len(request.instructions or "")
    last_user = ""
    tool_rounds = 0
    for message in request.messages:
        for part in message.content:
            if isinstance(part, TextPart):
                chars += len(part.text)
            elif isinstance(part, ToolResultPart):
                chars += len(part.content)
            elif isinstance(part, ToolCallPart):
                tool_rounds += 1
        if message.role == "user":
            texts = [p.text for p in message.content if isinstance(p, TextPart)]
            if texts:
                last_user = " ".join(texts)
    return Signals(
        family=request.model_profile.split(".", 1)[0],
        input_chars=chars,
        prompt_chars=len(last_user),
        messages=len(request.messages),
        tools_offered=len(request.tools or ()),
        tool_rounds=tool_rounds,
        structured=request.response_schema is not None,
        last_user_text=last_user,
    )


def classify(request: ModelRequest, *, fixed: Tier | None = None) -> Decision:
    """Pick a tier. Order: explicit hint > fixed profile tier > task family > heuristics."""
    hint = request.metadata.complexity_hint if request.metadata else None
    if hint is not None:
        return Decision(Tier(hint), ("caller_hint",))
    if fixed is not None:
        return Decision(fixed, ("profile_tier",))
    s = signals(request)
    family_tier = FAMILY_TIERS.get(s.family)
    if family_tier is not None:
        # A summary of a huge input still needs a model that can hold it well.
        if family_tier is Tier.FAST and s.input_chars > DEEP_MIN_INPUT_CHARS:
            return Decision(Tier.STANDARD, (f"family:{s.family}", "large_input"))
        return Decision(family_tier, (f"family:{s.family}",))
    return _heuristic(s)


def _heuristic(s: Signals) -> Decision:
    deep: list[str] = []
    if s.input_chars >= DEEP_MIN_INPUT_CHARS:
        deep.append("large_input")
    if s.messages >= DEEP_MIN_MESSAGES:
        deep.append("long_conversation")
    if s.tool_rounds >= DEEP_MIN_TOOL_ROUNDS:
        deep.append("multi_step_tools")
    if s.prompt_chars >= DEEP_MIN_PROMPT_CHARS_FOR_INTENT and _DEEP_INTENT.search(s.last_user_text):
        deep.append("reasoning_intent")
    if deep:
        return Decision(Tier.DEEP, tuple(deep))
    simple = (s.input_chars <= FAST_MAX_INPUT_CHARS and s.prompt_chars <= FAST_MAX_PROMPT_CHARS
              and s.tools_offered == 0 and not s.structured and s.messages <= 2)
    if simple and _FAST_INTENT.search(s.last_user_text):
        return Decision(Tier.FAST, ("simple_fast_intent",))
    if simple and s.prompt_chars <= 120 and not _STANDARD_INTENT.search(s.last_user_text):
        return Decision(Tier.FAST, ("short_simple_request",))
    return Decision(Tier.STANDARD, ("default",))
