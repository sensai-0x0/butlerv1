"""Raw, redacted observations captured from agent sessions, git, and test runs."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum

from ._common import Attributes, new_id, utc_now

MAX_SUMMARY_CHARS = 280


class ExperienceKind(StrEnum):
    SESSION_START = "session_start"
    PROMPT = "prompt"
    TOOL_USE = "tool_use"
    TOOL_FAILURE = "tool_failure"
    GUARD_DENIAL = "guard_denial"
    TEST_RESULT = "test_result"
    GIT_EVENT = "git_event"
    SUBAGENT_STOP = "subagent_stop"
    COMPACT = "compact"
    STOP = "stop"
    SESSION_END = "session_end"
    DECISION = "decision"  # fast loop: a structured decision or a status change to one
    TASK = "task"  # task-state memory: a task started, moved, or checkpointed


@dataclass(frozen=True, slots=True)
class Experience:
    session_id: str
    kind: ExperienceKind
    summary: str
    source: str
    attributes: Attributes = ()
    occurred_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("exp"))

    def __post_init__(self) -> None:
        if not self.session_id:
            raise ValueError("Experience.session_id is required")
        if len(self.summary) > MAX_SUMMARY_CHARS:
            raise ValueError(f"Experience.summary exceeds {MAX_SUMMARY_CHARS} chars")

    def attr(self, key: str, default: str = "") -> str:
        return dict(self.attributes).get(key, default)

    @property
    def is_failure(self) -> bool:
        if self.kind in (ExperienceKind.TOOL_FAILURE, ExperienceKind.GUARD_DENIAL):
            return True
        return self.kind is ExperienceKind.TEST_RESULT and self.attr("status") == "failed"
