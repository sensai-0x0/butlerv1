"""Amendment overlays (mem_agent): change what agents read without touching the original memory revision.

An amendment changes a memory's title, summary or confidence. The original revision stays sealed and unchanged.
Agents read the effective view: the original with its applied amendments on top, in the order they were made.
Confidence can only go down through an amendment, because model output is never verification. Withdrawing an
amendment (a new revision of the amendment, status `withdrawn`) brings the original back.

The judge's verdicts and the editor's output come from a model and are untrusted: anything that does not parse
exactly is dropped, and a dropped item never changes memory.
"""

from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass
from enum import StrEnum
from typing import Any, Literal

from pydantic import Field, ValidationError, model_validator

from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.primitives import Id, StrictModel, Timestamp, Unit, Workspace, sha256_hex

MAX_TITLE = 200
MAX_SUMMARY = 2000
MAX_REASON = 500


class AmendmentStatus(StrEnum):
    PROPOSED = "proposed"  # waiting for a person (the memory is approved)
    APPLIED = "applied"
    WITHDRAWN = "withdrawn"
    REJECTED = "rejected"


S = AmendmentStatus
MOVES: dict[AmendmentStatus, frozenset[AmendmentStatus]] = {
    S.PROPOSED: frozenset({S.APPLIED, S.REJECTED, S.WITHDRAWN}),
    S.APPLIED: frozenset({S.WITHDRAWN}),
}


def can_move(current: AmendmentStatus, target: AmendmentStatus) -> bool:
    return target in MOVES.get(current, frozenset())


class AmendmentAuthor(StrictModel):
    judge_model: str = Field(min_length=1, max_length=64)
    editor_model: str = Field(min_length=1, max_length=64)
    prompt_version: str = Field(min_length=1, max_length=64)


class MemoryAmendment(StrictModel):
    amendment_id: Id
    workspace_id: Workspace
    memory_id: Id
    base_revision: int = Field(ge=1)
    title: str | None = Field(default=None, min_length=1, max_length=MAX_TITLE)
    summary: str | None = Field(default=None, min_length=1, max_length=MAX_SUMMARY)
    confidence: Unit | None = None
    reason: str = Field(min_length=1, max_length=MAX_REASON)
    value_before: Unit
    value_after: Unit
    author: AmendmentAuthor
    status: AmendmentStatus
    created_at: Timestamp

    @model_validator(mode="after")
    def _changes_something(self) -> MemoryAmendment:
        if self.title is None and self.summary is None and self.confidence is None:
            raise ValueError("an amendment that changes nothing is not an amendment")
        return self



def amendment_content_id(amendment: MemoryAmendment) -> str:
    """The id is the hash of what the amendment changes and where: approving the id approves the text.

    A rerun that writes the same text gets the same id; any later change to the text no longer matches its id.
    """
    content = {"memory_id": amendment.memory_id, "base_revision": amendment.base_revision,
               "title": amendment.title, "summary": amendment.summary, "confidence": amendment.confidence}
    return "amd-" + sha256_hex(content)[:32]


@dataclass(frozen=True)
class EffectiveMemory:
    record: SupervisorMemoryRecord  # the original with applied amendments on top; never stored
    amendment_ids: tuple[str, ...]


def effective(record: SupervisorMemoryRecord, amendments: Iterable[MemoryAmendment]) -> EffectiveMemory:
    applied = sorted((a for a in amendments if a.memory_id == record.memory_id and a.status is S.APPLIED),
                     key=lambda a: (a.created_at, a.amendment_id))
    update: dict[str, Any] = {}
    confidence = record.confidence
    for amendment in applied:
        if amendment.title is not None:
            update["title"] = amendment.title
        if amendment.summary is not None:
            update["summary"] = amendment.summary
        if amendment.confidence is not None:
            confidence = min(confidence, amendment.confidence)
    update["confidence"] = confidence
    return EffectiveMemory(record.model_copy(update=update), tuple(a.amendment_id for a in applied))


# --- model output (untrusted) --------------------------------------------------------------------------------

Action = Literal["keep", "amend", "merge", "retire"]


class JudgeVerdict(StrictModel):
    memory_id: Id
    value: Unit
    action: Action
    reason: str = Field(min_length=1, max_length=300)
    merge_with: Id | None = None

    @model_validator(mode="after")
    def _merge_has_target(self) -> JudgeVerdict:
        if self.action == "merge" and (self.merge_with is None or self.merge_with == self.memory_id):
            raise ValueError("merge needs another memory to merge with")
        return self


class EditOutput(StrictModel):
    memory_id: Id
    title: str | None = Field(default=None, min_length=1, max_length=MAX_TITLE)
    summary: str | None = Field(default=None, min_length=1, max_length=MAX_SUMMARY)
    expected_value: Unit
    reason: str = Field(min_length=1, max_length=MAX_REASON)

    @model_validator(mode="after")
    def _changes_something(self) -> EditOutput:
        if self.title is None and self.summary is None:
            raise ValueError("an edit must change the title or the summary")
        return self


JUDGE_SCHEMA: dict[str, Any] = {
    "type": "object", "required": ["verdicts"], "additionalProperties": False,
    "properties": {"verdicts": {"type": "array", "maxItems": 40, "items": {
        "type": "object", "required": ["memory_id", "value", "action", "reason"], "additionalProperties": False,
        "properties": {"memory_id": {"type": "string"}, "value": {"type": "number", "minimum": 0, "maximum": 1},
                       "action": {"enum": ["keep", "amend", "merge", "retire"]},
                       "reason": {"type": "string", "maxLength": 300}, "merge_with": {"type": "string"}}}}},
}
EDIT_SCHEMA: dict[str, Any] = {
    "type": "object", "required": ["memory_id", "expected_value", "reason"], "additionalProperties": False,
    "properties": {"memory_id": {"type": "string"}, "title": {"type": "string", "maxLength": MAX_TITLE},
                   "summary": {"type": "string", "maxLength": MAX_SUMMARY},
                   "expected_value": {"type": "number", "minimum": 0, "maximum": 1},
                   "reason": {"type": "string", "maxLength": MAX_REASON}},
}


def parse_verdicts(output: Any, known: set[str]) -> list[JudgeVerdict]:
    """Valid verdicts about memory the judge was shown; everything else is dropped."""
    items = output.get("verdicts") if isinstance(output, dict) else None
    if not isinstance(items, list):
        return []
    verdicts: list[JudgeVerdict] = []
    for item in items:
        try:
            verdict = JudgeVerdict.model_validate(item)
        except ValidationError:
            continue
        if verdict.memory_id in known and (verdict.merge_with is None or verdict.merge_with in known):
            verdicts.append(verdict)
    return verdicts


def parse_edit(output: Any, memory_id: str) -> EditOutput | None:
    try:
        edit = EditOutput.model_validate(output)
    except ValidationError:
        return None
    return edit if edit.memory_id == memory_id else None
