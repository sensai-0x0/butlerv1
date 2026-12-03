"""mem_agent domain: amendment overlays on untouched originals, and strict parsing of model output."""

from __future__ import annotations

import pytest
from pydantic import ValidationError

import factories as f
from butler_supervisor.domain.amendments import (
    AmendmentStatus,
    MemoryAmendment,
    can_move,
    effective,
    parse_edit,
    parse_verdicts,
)
from butler_supervisor.domain.memory import SupervisorMemoryRecord

S = AmendmentStatus
ORIGINAL = SupervisorMemoryRecord.model_validate(f.memory_record(memory_id="mem-1", confidence=0.7))
AUTHOR = {"judge_model": "claude-opus-5-5", "editor_model": "claude-sonnet-5-5", "prompt_version": "supervise-v1"}


def _amendment(amendment_id: str = "amd-1", **overrides: object) -> MemoryAmendment:
    fields: dict[str, object] = {
        "amendment_id": amendment_id, "workspace_id": "ws-local", "memory_id": "mem-1", "base_revision": 1,
        "summary": "When a question asks how to do something, search procedural memory before semantic memory.",
        "reason": "Too vague to act on; states the fix.", "value_before": 0.4, "value_after": 0.8,
        "author": AUTHOR, "status": "applied", "created_at": f.T2,
    }
    fields.update(overrides)
    return MemoryAmendment.model_validate(fields)


def test_effective_view_overlays_applied_amendments_and_leaves_the_original() -> None:
    view = effective(ORIGINAL, [_amendment()])
    assert view.record.summary.startswith("When a question asks how")
    assert view.record.title == ORIGINAL.title and view.amendment_ids == ("amd-1",)
    assert ORIGINAL.summary == f.memory_record()["summary"]  # the original object is untouched


def test_only_applied_amendments_count_and_later_ones_win() -> None:
    later = _amendment("amd-2", title="Search routines first for how-to questions", created_at="2026-12-05T00:00:00Z")
    proposed = _amendment("amd-3", summary="Never shown", status="proposed")
    withdrawn = _amendment("amd-4", summary="Also never shown", status="withdrawn")
    view = effective(ORIGINAL, [later, proposed, withdrawn, _amendment()])
    assert view.amendment_ids == ("amd-1", "amd-2")
    assert view.record.title == "Search routines first for how-to questions"
    assert "Never shown" not in view.record.summary


def test_amendments_for_other_memory_are_ignored() -> None:
    assert effective(ORIGINAL, [_amendment(memory_id="mem-other")]).amendment_ids == ()


def test_an_amendment_changes_something_and_never_raises_confidence() -> None:
    with pytest.raises(ValidationError, match="changes nothing"):
        _amendment(summary=None)
    lowered = _amendment(confidence=0.5)
    assert effective(ORIGINAL, [lowered]).record.confidence == 0.5
    raised = _amendment(confidence=0.95)
    assert effective(ORIGINAL, [raised]).record.confidence == 0.7  # model output is never verification


def test_amendment_status_moves() -> None:
    assert can_move(S.PROPOSED, S.APPLIED) and can_move(S.APPLIED, S.WITHDRAWN)
    assert not can_move(S.WITHDRAWN, S.APPLIED) and not can_move(S.REJECTED, S.APPLIED)


def test_verdicts_are_untrusted_model_output() -> None:
    output = {"verdicts": [
        {"memory_id": "mem-1", "value": 0.3, "action": "amend", "reason": "vague"},
        {"memory_id": "mem-2", "value": 0.9, "action": "keep", "reason": "clear"},
        {"memory_id": "mem-3", "value": 0.2, "action": "merge", "reason": "dup"},  # merge without a target
        {"memory_id": "mem-unknown", "value": 0.1, "action": "retire", "reason": "x"},  # not offered
        {"memory_id": "mem-4", "value": 7, "action": "keep", "reason": "out of range"},
        "garbage",
    ]}
    verdicts = parse_verdicts(output, known={"mem-1", "mem-2", "mem-3", "mem-4"})
    assert [(v.memory_id, v.action) for v in verdicts] == [("mem-1", "amend"), ("mem-2", "keep")]
    assert parse_verdicts(None, known={"mem-1"}) == [] and parse_verdicts({"verdicts": 3}, known=set()) == []


def test_edits_are_validated_against_the_memory_they_amend() -> None:
    good = parse_edit({"memory_id": "mem-1", "summary": "Clearer text.", "expected_value": 0.8, "reason": "r"},
                      "mem-1")
    assert good is not None and good.summary == "Clearer text." and good.title is None
    assert parse_edit({"memory_id": "mem-2", "summary": "x", "expected_value": 0.8, "reason": "r"}, "mem-1") is None
    assert parse_edit({"memory_id": "mem-1", "expected_value": 0.8, "reason": "r"}, "mem-1") is None  # no change
    assert parse_edit({"memory_id": "mem-1", "summary": "y" * 3000, "expected_value": 0.8, "reason": "r"},
                      "mem-1") is None
