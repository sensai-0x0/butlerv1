"""Behaviour bundle hashing and canonical loading; the stdio protocol; package isolation."""

from __future__ import annotations

import json
import re
import typing
from pathlib import Path

import pytest
from pydantic import ValidationError

import factories as f
from butler_supervisor.api import protocol
from butler_supervisor.domain.bundles import BehaviourBundle, load_canonical
from butler_supervisor.domain.primitives import sha256_hex

PACKAGE = Path(__file__).resolve().parents[1] / "src/butler_supervisor"
RUNTIME = Path(__file__).resolve().parents[2] / "src/butler_runtime"


# --- bundles ----------------------------------------------------------------------------------------------


def test_bundle_version_is_sha256_of_canonical_bytes() -> None:
    bundle = BehaviourBundle.model_validate(f.bundle())
    raw = bundle.canonical_bytes()
    assert bundle.version() == sha256_hex(json.loads(raw)) and len(bundle.version()) == 64
    assert load_canonical(raw, bundle.version()) == bundle


def test_load_canonical_refuses_other_bytes() -> None:
    bundle = BehaviourBundle.model_validate(f.bundle())
    pretty = json.dumps(bundle.model_dump(mode="json", exclude_none=True), indent=2).encode()
    with pytest.raises(ValueError, match="not canonical"):
        load_canonical(pretty)
    with pytest.raises(ValueError, match="expected version"):
        load_canonical(bundle.canonical_bytes(), "0" * 64)


def test_bundle_change_changes_version() -> None:
    base = BehaviourBundle.model_validate(f.bundle())
    data = f.bundle()
    data["retrieval_plan"]["per_tier_quota"] = 2
    assert BehaviourBundle.model_validate(data).version() != base.version()


@pytest.mark.parametrize("mutate", [
    lambda d: d["prompt_versions"].update(chat="plan-v1"),
    lambda d: d["retrieval_plan"]["family_tiers"].update(chat=["semantic", "semantic"]),
    lambda d: d["retrieval_plan"]["family_tiers"].update(chat=[]),
])
def test_bundle_rules(mutate: typing.Callable[[dict], None]) -> None:
    data = f.bundle()
    mutate(data)
    with pytest.raises(ValidationError):
        BehaviourBundle.model_validate(data)


# --- protocol ---------------------------------------------------------------------------------------------


def test_method_table_matches_method_names_and_has_no_authority() -> None:
    names = set(typing.get_args(protocol.SupervisorMethod))
    assert names == set(protocol.METHOD_MODELS)
    assert not any(word in name for name in names for word in ("approve", "promote", "stage", "sign"))


@pytest.mark.parametrize("frame", [
    {"protocol_version": 1, "id": "a", "method": "supervisor.status"},  # no params
    {"protocol_version": 1, "id": "a", "method": "supervisor.status", "params": {}, "in_reply_to": "b"},
    {"protocol_version": 1, "id": "a", "in_reply_to": "b"},  # neither result nor error
    {"protocol_version": 1, "id": "a", "in_reply_to": "b", "result": {}, "error": {"code": "internal", "message": "m"}},
])
def test_envelope_shape_rules(frame: dict) -> None:
    with pytest.raises(ValidationError):
        protocol.SupervisorEnvelope.model_validate(frame)


def test_parse_params() -> None:
    assert protocol.parse_params("supervisor.status", {}) is None
    with pytest.raises(ValueError):
        protocol.parse_params("supervisor.status", {"x": 1})
    params = protocol.parse_params("supervisor.ingest", {"events": [f.event("goal.decided")]})
    assert isinstance(params, protocol.IngestParams) and params.events[0].event_type == "goal.decided"


def test_model_calls_are_supervise_profiles_with_bounded_evidence() -> None:
    ok = {"profile": "supervise.reflect", "evidence": {"n": 1}, "response_schema": {"type": "object"}}
    protocol.HostModelGenerateParams.model_validate(ok)
    for bad in ({**ok, "profile": "chat.default"}, {**ok, "evidence": {"blob": "x" * 70_000}}):
        with pytest.raises(ValidationError):
            protocol.HostModelGenerateParams.model_validate(bad)


def test_reflect_result_is_one_of() -> None:
    assert protocol.ReflectResult(deferred_reason="budget").reflection_id is None
    for bad in ({}, {"reflection_id": "r", "deferred_reason": "budget"}):
        with pytest.raises(ValidationError):
            protocol.ReflectResult.model_validate(bad)


# --- isolation (ADR-0016, ADR-0020) -------------------------------------------------------------------------


def _importers(root: Path, module: str) -> list[str]:
    pattern = re.compile(rf"^\s*(from|import)\s+{module}\b", re.MULTILINE)
    return [p.name for p in root.rglob("*.py") if pattern.search(p.read_text(encoding="utf-8"))]


def test_supervisor_never_imports_engineering_intelligence() -> None:
    assert _importers(PACKAGE, "butler_intelligence") == []


def test_runtime_never_imports_the_supervisor() -> None:
    assert _importers(RUNTIME, "butler_supervisor") == []
    assert _importers(RUNTIME, "butler_intelligence") == []


def test_import_detector_works(tmp_path: Path) -> None:
    (tmp_path / "m.py").write_text('"""mentions butler_intelligence"""\nfrom butler_intelligence import x\n')
    assert _importers(tmp_path, "butler_intelligence") == ["m.py"]
