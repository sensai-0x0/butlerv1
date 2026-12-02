"""Supervision contracts (ADR-0008): shape-only reflection, card bounds, memory tiers, lesson arguments."""

from __future__ import annotations

import json
import typing
from pathlib import Path

import pytest
from pydantic import BaseModel, ValidationError

from butler_runtime.api.messages import ModelResponse, RequestMetadata
from butler_runtime.api.methods import MemoryItem, MemorySearchParams
from butler_runtime.api.supervision import (
    LessonProposal,
    ReasoningCard,
    ReflectionCardOutput,
    TiersReturned,
    TurnReflection,
)

SCHEMA_PATH = Path(__file__).resolve().parents[3] / "shared/schemas/runtime/Supervision.schema.json"
SCHEMA = json.loads(SCHEMA_PATH.read_text())


def _leaf_types(annotation: object) -> set[object]:
    origin = typing.get_origin(annotation)
    if origin is typing.Annotated:
        return _leaf_types(typing.get_args(annotation)[0])
    if annotation is Ellipsis:
        return set()
    if origin is None:
        if isinstance(annotation, type) and issubclass(annotation, BaseModel):
            return {t for f in annotation.model_fields.values() for t in _leaf_types(f.annotation)}
        return {annotation}
    if origin is typing.Literal:
        return {type(v) for v in typing.get_args(annotation)}
    return {t for arg in typing.get_args(annotation) for t in _leaf_types(arg)}


def test_turn_reflection_is_shape_only() -> None:
    leaves = _leaf_types(TurnReflection) - {type(None)}
    # Strings appear only as Literal enum values; no free-text str fields.
    assert leaves <= {int, bool, str}
    for name, field in TurnReflection.model_fields.items():
        assert field.annotation is not str, name
    with pytest.raises(ValidationError):
        TurnReflection.model_validate({**_reflection(), "note": "free text"})


def _reflection() -> dict:
    return {"v": 1, "memoryTiersQueried": ["semantic"], "memoryTiersReturned": {"semantic": 1},
            "memoryTiersCited": ["semantic"], "missing": [], "citationCoverage": "full",
            "cardStatus": "skipped", "lessonOutcome": "none"}


def test_reflection_fields_match_schema() -> None:
    wire = TurnReflection.model_validate(_reflection()).to_wire()
    assert set(SCHEMA["$defs"]["TurnReflection"]["required"]) <= set(wire)
    returned = SCHEMA["$defs"]["TurnReflection"]["properties"]["memoryTiersReturned"]["properties"]
    assert set(TiersReturned.model_fields) == set(returned)


def test_card_bounds() -> None:
    card = {"basedOn": [{"memoryTier": "working"}], "assumptions": [], "confidence": "low", "openQuestions": []}
    assert ReasoningCard.model_validate(card).to_wire() == card
    with pytest.raises(ValidationError):
        ReasoningCard.model_validate({**card, "assumptions": ["a"] * 4})
    with pytest.raises(ValidationError):
        ReasoningCard.model_validate({**card, "basedOn": [{"sourceIndex": 21, "memoryTier": "semantic"}]})
    with pytest.raises(ValidationError):
        ReasoningCard.model_validate({**card, "nextStep": "x" * 201})


def test_card_output_schema_matches_model() -> None:
    schema_props = set(SCHEMA["$defs"]["ReflectionCardOutput"]["properties"])
    assert schema_props == set(ReflectionCardOutput.model_fields)
    output = ReflectionCardOutput.model_validate({
        "cited": [1], "used_conversation": True, "assumptions": [], "confidence": "high", "open_questions": [],
        "missing": ["none"], "lesson": {"kind": "decision", "text": "Annual pricing", "cited": [1]}})
    assert output.lesson is not None and output.lesson.kind == "decision"


def test_memory_tiers_on_search_and_items() -> None:
    params = MemorySearchParams.model_validate({"query": "q", "limit": 3, "memoryTiers": ["procedural"]})
    assert params.memory_tiers == ("procedural",)
    for tiers in (["working"], [], ["semantic", "semantic"], ["normative"]):
        with pytest.raises(ValidationError):
            MemorySearchParams.model_validate({"query": "q", "limit": 3, "memoryTiers": tiers})
    item = MemoryItem.model_validate({"id": "a", "snippet": "s", "sourceRef": "note:1", "sensitivity": "normal",
                                      "memoryTier": "semantic"})
    assert item.to_wire()["memoryTier"] == "semantic"


def test_supervision_metadata_and_response_fields() -> None:
    assert RequestMetadata.model_validate({"supervision": "card"}).supervision == "card"
    with pytest.raises(ValidationError):
        RequestMetadata.model_validate({"supervision": "always"})
    base = {"requestId": "r", "content": "a", "structuredOutput": None, "toolCalls": [], "finishReason": "stop",
            "usage": {"inputTokens": 1, "outputTokens": 1}, "provider": "fake", "model": "m"}
    response = ModelResponse.model_validate({**base, "bundleVersion": "f" * 64, "reflection": _reflection()})
    wire = response.to_wire()
    assert wire["bundleVersion"] == "f" * 64 and wire["reflection"]["cardStatus"] == "skipped" and "card" not in wire
    with pytest.raises(ValidationError):
        ModelResponse.model_validate({**base, "bundleVersion": "F" * 64})


def test_lesson_proposal_arguments() -> None:
    proposal = LessonProposal.model_validate({"kind": "fact", "text": "Sam owns pricing", "sourceRefs": ["note:1"]})
    assert proposal.to_arguments() == {"kind": "fact", "text": "Sam owns pricing", "sourceRefs": ["note:1"]}
    with pytest.raises(ValidationError):
        LessonProposal.model_validate({"kind": "rule", "text": "x", "sourceRefs": []})
