"""Schema parity and shared fixtures: models are the source; committed schemas and fixtures must agree."""

from __future__ import annotations

import json
import typing
from pathlib import Path

import pytest
from jsonschema import Draft202012Validator
from pydantic import TypeAdapter, ValidationError

from butler_supervisor import schema_export
from butler_supervisor.api.protocol import SupervisorEnvelope
from butler_supervisor.domain.events import EVENT_TYPES, SupervisorEvent, TurnReflectionPayload

REPO = Path(__file__).resolve().parents[4]
FIXTURES = REPO / "shared/schemas/fixtures/supervisor"
ADAPTERS: dict[str, TypeAdapter] = {
    name: (target if isinstance(target, TypeAdapter) else TypeAdapter(target))
    for name, target in schema_export.SINGLE.items()
} | {"SupervisorProtocol": TypeAdapter(SupervisorEnvelope)}


def _fixtures(kind: str) -> list[tuple[str, str, dict]]:
    return [(d.name, f.stem, json.loads(f.read_text())) for d in sorted(FIXTURES.iterdir()) if d.is_dir()
            for f in sorted((d / kind).glob("*.json"))]


def test_committed_schemas_match_models() -> None:
    assert schema_export.stale() == []


def test_export_is_deterministic_and_valid(tmp_path: Path) -> None:
    assert schema_export.main(["--write", "--dir", str(tmp_path)]) == 0
    assert schema_export.main(["--check", "--dir", str(tmp_path)]) == 0
    for path in tmp_path.glob("*.json"):
        Draft202012Validator.check_schema(json.loads(path.read_text()))
    (tmp_path / "Finding.schema.json").write_text("{}")
    assert schema_export.main(["--check", "--dir", str(tmp_path)]) == 1


def test_every_schema_has_fixtures() -> None:
    folders = {d.name for d in FIXTURES.iterdir() if d.is_dir()}
    assert set(ADAPTERS) == folders


def _ids(value: object) -> str:
    return value if isinstance(value, str) else ""


@pytest.mark.parametrize(("schema", "name", "data"), _fixtures("valid"), ids=_ids)
def test_valid_fixtures_parse(schema: str, name: str, data: dict) -> None:
    ADAPTERS[schema].validate_python(data)


@pytest.mark.parametrize(("schema", "name", "data"), _fixtures("invalid"), ids=_ids)
def test_invalid_fixtures_rejected(schema: str, name: str, data: dict) -> None:
    with pytest.raises(ValidationError):
        ADAPTERS[schema].validate_python(data)


def test_every_event_type_has_a_valid_fixture() -> None:
    names = {f.stem for f in (FIXTURES / "SupervisorEvent/valid").glob("*.json")}
    assert {t.replace(".", "_") for t in EVENT_TYPES} == names
    union = typing.get_args(typing.get_args(SupervisorEvent)[0])
    literals = {typing.get_args(cls.model_fields["event_type"].annotation)[0] for cls in union}
    assert literals == set(EVENT_TYPES)


def test_reflection_payload_enums_match_runtime_contract() -> None:
    runtime = json.loads((REPO / "shared/schemas/runtime/Supervision.schema.json").read_text())["$defs"]
    reflection = runtime["TurnReflection"]["properties"]
    fields = TurnReflectionPayload.model_fields
    for wire, field in [("citationCoverage", "citation_coverage"), ("cardStatus", "card_status"),
                        ("lessonOutcome", "lesson_outcome")]:
        assert set(reflection[wire]["enum"]) == set(typing.get_args(fields[field].annotation)), wire
    assert set(runtime["MissingKind"]["enum"]) == set(typing.get_args(typing.get_args(fields["missing"].annotation)[0]))
