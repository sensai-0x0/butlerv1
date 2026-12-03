"""Tests for the layered environment config build.

    uv run --with pyyaml --with jsonschema --with pytest pytest -q shared/config/tests
"""
from __future__ import annotations

import json
import pathlib
import shutil
import sys

import pytest
import yaml

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import build_config as bc  # noqa: E402

ENVIRONMENTS = ("development", "staging", "production")


@pytest.fixture
def config_dir(tmp_path: pathlib.Path) -> pathlib.Path:
    target = tmp_path / "config"
    shutil.copytree(bc.CONFIG_DIR, target)
    return target


def write_layer(config_dir: pathlib.Path, name: str, data: dict) -> None:
    (config_dir / f"{name}.yaml").write_text(yaml.safe_dump(data), encoding="utf-8")


def outputs(tmp_path: pathlib.Path) -> dict[str, pathlib.Path]:
    return {name: tmp_path / "out" / path.name for name, path in bc.OUTPUTS.items()}


# --- merging ------------------------------------------------------------------------------------


def test_deep_merge_returns_a_new_object_and_overlays_nested_keys() -> None:
    base = {"a": {"b": 1, "c": [1, 2]}, "d": 1}
    overlay = {"a": {"b": 2}, "e": 3}
    merged = bc.deep_merge(base, overlay)
    assert merged == {"a": {"b": 2, "c": [1, 2]}, "d": 1, "e": 3}
    assert base == {"a": {"b": 1, "c": [1, 2]}, "d": 1}
    assert merged["a"] is not base["a"]


def test_lists_are_replaced_not_concatenated() -> None:
    assert bc.deep_merge({"k": [1, 2]}, {"k": [3]}) == {"k": [3]}


def test_repository_config_is_valid_for_every_environment() -> None:
    configs, problems = bc.load_environments(bc.CONFIG_DIR)
    assert problems == []
    assert tuple(configs) == ENVIRONMENTS
    assert {c["environment"] for c in configs.values()} == set(ENVIRONMENTS)


def test_environments_are_isolated_and_production_keeps_shipped_names() -> None:
    configs, _ = bc.load_environments(bc.CONFIG_DIR)
    prod = configs["production"]
    assert prod["keychain"]["service"] == "com.metacogna.butler"
    assert prod["storage"]["appSupportDirectoryName"] == "Butler"
    assert prod["credentials"]["source"] == "keychain"
    assert prod["tracing"]["langsmith"]["enabled"] is False
    assert configs["development"]["credentials"]["source"] == "dotenv"
    assert len({c["keychain"]["service"] for c in configs.values()}) == 3
    assert len({c["storage"]["appSupportDirectoryName"] for c in configs.values()}) == 3


# --- validation ---------------------------------------------------------------------------------


def test_unknown_keys_are_rejected(config_dir: pathlib.Path) -> None:
    write_layer(config_dir, "staging", {"logging": {"runtime": "info", "chrome": "info", "swift": "info"}})
    _, problems = bc.load_environments(config_dir)
    assert any("staging" in p and "swift" in p for p in problems)


def test_secret_shaped_values_are_rejected(config_dir: pathlib.Path) -> None:
    fake_key = "sk-ant-" + "a1B2c3D4e5F6g7H8i9J0"
    write_layer(config_dir, "development", {"tracing": {"langsmith": {"project": fake_key}}})
    _, problems = bc.load_environments(config_dir)
    assert any("secret" in p for p in problems)
    assert all(fake_key not in p for p in problems)


@pytest.mark.parametrize(
    ("overlay", "message"),
    [
        ({"credentials": {"source": "dotenv"}}, "production must read credentials from the Keychain"),
        ({"tracing": {"langsmith": {"enabled": True}}}, "production must not enable tracing"),
        ({"tracing": {"langsmith": {"includeContent": True}}}, "production must not include content"),
        ({"keychain": {"service": "com.metacogna.butler.prod"}}, "production keychain service"),
    ],
)
def test_production_invariants(config_dir: pathlib.Path, overlay: dict, message: str) -> None:
    write_layer(config_dir, "production", overlay)
    _, problems = bc.load_environments(config_dir)
    assert any(message in p for p in problems), problems


def test_staging_may_not_use_dotenv(config_dir: pathlib.Path) -> None:
    write_layer(config_dir, "staging", {"credentials": {"source": "dotenv"}})
    _, problems = bc.load_environments(config_dir)
    assert any("only development may read dotenv" in p for p in problems)


def test_shared_keychain_service_is_rejected(config_dir: pathlib.Path) -> None:
    write_layer(config_dir, "staging", {"keychain": {"service": "com.metacogna.butler"}})
    _, problems = bc.load_environments(config_dir)
    assert any("keychain.service" in p and "shared" in p for p in problems)


def test_missing_layer_is_reported(config_dir: pathlib.Path) -> None:
    (config_dir / "staging.yaml").unlink()
    _, problems = bc.load_environments(config_dir)
    assert any("staging.yaml" in p for p in problems)


def test_non_mapping_layer_is_reported(config_dir: pathlib.Path) -> None:
    (config_dir / "staging.yaml").write_text("- not\n- a mapping\n", encoding="utf-8")
    _, problems = bc.load_environments(config_dir)
    assert any("staging.yaml" in p and "mapping" in p for p in problems)


# --- rendering ----------------------------------------------------------------------------------


def test_swift_output_declares_every_environment_and_provider() -> None:
    configs, _ = bc.load_environments(bc.CONFIG_DIR)
    swift = bc.render_swift(configs)
    assert swift.startswith("// Generated by shared/config/build_config.py")
    for env in ENVIRONMENTS:
        assert f"static let {env} = AppConfig(" in swift
    assert '"butler.gemini.secret"' in swift
    assert "credentialSource: .dotenv" in swift


def test_typescript_output_carries_only_chrome_settings() -> None:
    configs, _ = bc.load_environments(bc.CONFIG_DIR)
    ts = bc.render_typescript(configs)
    assert "keychain" not in ts and "envKeys" not in ts
    assert '"logLevel": "debug"' in ts


def test_json_output_round_trips() -> None:
    configs, _ = bc.load_environments(bc.CONFIG_DIR)
    assert json.loads(bc.render_json(configs)) == configs


def test_env_example_lists_key_names_with_empty_values() -> None:
    configs, _ = bc.load_environments(bc.CONFIG_DIR)
    text = bc.render_env_example(configs["development"])
    assert text.startswith(bc.ENV_EXAMPLE_HEADER)
    assignments = [line for line in text.splitlines() if line and not line.startswith("#")]
    assert "ANTHROPIC_API_KEY=" in assignments
    assert "LANGSMITH_PROJECT=" in assignments
    assert all(line.endswith("=") for line in assignments)


# --- build / check ------------------------------------------------------------------------------


def test_build_writes_then_check_passes_and_detects_drift(tmp_path: pathlib.Path) -> None:
    targets = outputs(tmp_path)
    assert bc.build(bc.CONFIG_DIR, targets, check=True) != []  # nothing written yet
    assert bc.build(bc.CONFIG_DIR, targets, check=False) == []
    assert bc.build(bc.CONFIG_DIR, targets, check=True) == []
    targets["swift"].write_text("// edited by hand\n", encoding="utf-8")
    problems = bc.build(bc.CONFIG_DIR, targets, check=True)
    assert any("stale" in p for p in problems)


def test_hand_written_env_example_is_never_overwritten(tmp_path: pathlib.Path) -> None:
    targets = outputs(tmp_path)
    targets["env_example"].parent.mkdir(parents=True)
    targets["env_example"].write_text("MY_OWN=\n", encoding="utf-8")
    problems = bc.build(bc.CONFIG_DIR, targets, check=False)
    assert any("hand-written" in p for p in problems)
    assert targets["env_example"].read_text(encoding="utf-8") == "MY_OWN=\n"


def test_invalid_config_writes_nothing(config_dir: pathlib.Path, tmp_path: pathlib.Path) -> None:
    write_layer(config_dir, "production", {"credentials": {"source": "dotenv"}})
    targets = outputs(tmp_path)
    assert bc.build(config_dir, targets, check=False) != []
    assert not any(path.exists() for path in targets.values())


def test_main_exit_codes(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(bc, "OUTPUTS", outputs(tmp_path))
    assert bc.main(["--check"]) == 1
    assert bc.main([]) == 0
    assert bc.main(["--check"]) == 0
