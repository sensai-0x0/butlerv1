"""Tests for the blueprint rules and build step.

    uv run --with pyyaml --with jsonschema --with pytest pytest -q shared/blueprints/tests
"""
from __future__ import annotations

import json
import pathlib
import sys

import pytest
import yaml

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import build_blueprints as bb  # noqa: E402
from blueprint_rules import find_cycle, semantic_errors  # noqa: E402

FIXTURES = bb.REPO / "shared/schemas/fixtures/goal-blueprint"


def fixtures(kind: str) -> list[pathlib.Path]:
    return sorted((FIXTURES / kind).glob("*.json"))


def load(path: pathlib.Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


@pytest.fixture(scope="module")
def validator():
    return bb.load_validator()


@pytest.mark.parametrize("path", fixtures("valid"), ids=lambda p: p.stem)
def test_valid_fixtures_pass(path, validator):
    assert bb.validate(load(path), validator) == []


@pytest.mark.parametrize("path", fixtures("invalid"), ids=lambda p: p.stem)
def test_schema_invalid_fixtures_fail_the_schema(path, validator):
    assert list(validator.iter_errors(load(path))), "schema should reject this fixture"


@pytest.mark.parametrize("path", fixtures("invalid-semantic"), ids=lambda p: p.stem)
def test_semantic_fixtures_pass_schema_but_fail_rules(path, validator):
    blueprint = load(path)
    assert not list(validator.iter_errors(blueprint)), "semantic fixtures must be schema-valid"
    assert semantic_errors(blueprint), "rules should reject this fixture"


def test_fixture_sets_are_not_empty():
    assert len(fixtures("valid")) >= 2
    assert len(fixtures("invalid")) >= 10
    assert len(fixtures("invalid-semantic")) >= 15


def test_cycle_is_reported_with_its_path():
    stages = [
        {"id": "a", "dependsOn": ["c"]},
        {"id": "b", "dependsOn": ["a"]},
        {"id": "c", "dependsOn": ["b"]},
    ]
    cycle = find_cycle(stages)
    assert cycle is not None and cycle[0] == cycle[-1]
    assert set(cycle) == {"a", "b", "c"}
    assert find_cycle([{"id": "a", "dependsOn": []}, {"id": "b", "dependsOn": ["a"]}]) is None


def write_source(directory: pathlib.Path, blueprint: dict, name: str | None = None) -> pathlib.Path:
    path = directory / "project" / f"{name or blueprint['id']}.yaml"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(yaml.safe_dump(blueprint, sort_keys=False), encoding="utf-8")
    return path


@pytest.fixture
def minimal() -> dict:
    return load(FIXTURES / "valid/minimal.json")


def test_build_writes_json_then_check_passes(tmp_path, minimal):
    src, out = tmp_path / "src", tmp_path / "out"
    write_source(src, minimal)
    assert bb.build(src, out, check=False) == []
    assert json.loads((out / "minimal.json").read_text()) == minimal
    assert bb.build(src, out, check=True) == []


def test_check_detects_missing_and_stale_output(tmp_path, minimal):
    src, out = tmp_path / "src", tmp_path / "out"
    write_source(src, minimal)
    assert any("missing or stale" in p for p in bb.build(src, out, check=True))
    bb.build(src, out, check=False)
    (out / "minimal.json").write_text("{}\n")
    assert any("missing or stale" in p for p in bb.build(src, out, check=True))


def test_check_detects_orphan_output_and_build_removes_it(tmp_path, minimal):
    src, out = tmp_path / "src", tmp_path / "out"
    write_source(src, minimal)
    out.mkdir()
    (out / "retired.json").write_text("{}\n")
    assert any("no source" in p for p in bb.build(src, out, check=True))
    assert bb.build(src, out, check=False) == []
    assert not (out / "retired.json").exists()


def test_invalid_source_blocks_every_write(tmp_path, minimal):
    src, out = tmp_path / "src", tmp_path / "out"
    write_source(src, minimal)
    broken = dict(minimal, id="broken", version="one")
    write_source(src, broken)
    problems = bb.build(src, out, check=False)
    assert any(p.startswith("project/broken.yaml: version") for p in problems)
    assert not out.exists()


def test_file_name_must_match_id(tmp_path, minimal):
    src = tmp_path / "src"
    write_source(src, minimal, name="something-else")
    assert any("must match id" in p for p in bb.build(src, tmp_path / "out", check=True))


def test_duplicate_ids_across_files_are_rejected(tmp_path, minimal):
    src = tmp_path / "src"
    write_source(src, minimal)
    other = src / "learning" / "minimal.yaml"
    other.parent.mkdir(parents=True)
    other.write_text(yaml.safe_dump(minimal), encoding="utf-8")
    assert any("more than once" in p for p in bb.build(src, tmp_path / "out", check=True))


def test_unparseable_yaml_is_reported(tmp_path):
    src = tmp_path / "src"
    (src / "x").mkdir(parents=True)
    (src / "x" / "bad.yaml").write_text("id: [unclosed\n")
    assert any("not valid YAML" in p for p in bb.build(src, tmp_path / "out", check=True))


def test_main_exit_codes(tmp_path, minimal, capsys):
    src, out = tmp_path / "src", tmp_path / "out"
    write_source(src, minimal)
    assert bb.main(["--check", "--source", str(src), "--output", str(out)]) == 1
    assert bb.main(["--source", str(src), "--output", str(out)]) == 0
    assert bb.main(["--check", "--source", str(src), "--output", str(out)]) == 0
    assert "PASS" in capsys.readouterr().out
