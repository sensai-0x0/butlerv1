"""Tests for the secrets-setup CLI. Standard library only; no real Keychain access.

    uv run --with pytest pytest -q shared/config/tests/test_butler_env.py
"""
from __future__ import annotations

import pathlib
import sys

import pytest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import butler_env as be  # noqa: E402

FAKE_SECRET = "value-that-must-never-be-printed"


@pytest.fixture
def configs() -> dict:
    return be.load_configs()


class FakeSecurity:
    """Records `security` invocations; reports the listed accounts as present."""

    def __init__(self, present: set[str]) -> None:
        self.present = present
        self.calls: list[list[str]] = []

    def __call__(self, args: list[str]) -> int:
        self.calls.append(args)
        return 0 if args[args.index("-a") + 1] in self.present else 44


# --- instructions -------------------------------------------------------------------------------


def test_development_instructions_point_at_the_dotenv_template(configs: dict) -> None:
    text = be.instructions("development", configs["development"])
    assert "cp .env.development.example .env.development" in text
    assert "ANTHROPIC_API_KEY" in text and "https://console.anthropic.com/settings/keys" in text
    assert "security add-generic-password" not in text.split("dev_call")[0]
    assert "never export" in text


@pytest.mark.parametrize("env", ["staging", "production"])
def test_keychain_instructions_prompt_for_the_value(configs: dict, env: str) -> None:
    config = configs[env]
    text = be.instructions(env, config)
    service = config["keychain"]["service"]
    for provider in config["credentials"]["providers"].values():
        line = f"security add-generic-password -U -s {service} -a {provider['keychainAccount']} -w"
        assert line in text
    assert "Settings" in text
    assert ".env" not in text.replace(".env.development", "")


def test_production_instructions_skip_developer_only_tracing(configs: dict) -> None:
    text = be.instructions("production", configs["production"])
    assert "tracing is disabled" in text


# --- check --------------------------------------------------------------------------------------


def test_dotenv_check_reports_presence_without_values(tmp_path: pathlib.Path, configs: dict) -> None:
    dotenv = tmp_path / ".env.development"
    dotenv.write_text(f"ANTHROPIC_API_KEY=\nCLAUDE_API_KEY={FAKE_SECRET}\nexport GEMINI_API_KEY=''\n", encoding="utf-8")
    lines, ok = be.check("development", configs["development"], dotenv_files=[dotenv])
    report = "\n".join(lines)
    assert ok
    assert FAKE_SECRET not in report
    assert "anthropic: set (CLAUDE_API_KEY)" in report
    assert "gemini: not set" in report


def test_required_missing_secret_fails(tmp_path: pathlib.Path, configs: dict) -> None:
    config = be.with_required(configs["development"], "gemini")
    lines, ok = be.check("development", config, dotenv_files=[tmp_path / "missing.env"])
    assert not ok
    assert any("gemini: MISSING (required)" in line for line in lines)


def test_keychain_check_tests_existence_only(configs: dict) -> None:
    config = configs["staging"]
    fake = FakeSecurity({"butler.provider.anthropic.key"})
    lines, ok = be.check("staging", config, security=fake)
    assert ok
    assert any("anthropic: set" in line for line in lines)
    assert any("gemini: not set" in line for line in lines)
    assert all("-w" not in call and "-g" not in call for call in fake.calls)
    assert all(call[call.index("-s") + 1] == config["keychain"]["service"] for call in fake.calls)


def test_dotenv_reader_ignores_comments_and_malformed_lines(tmp_path: pathlib.Path) -> None:
    dotenv = tmp_path / ".env"
    dotenv.write_text("# ANTHROPIC_API_KEY=x\nnot a line\nGEMINI_API_KEY = \"x\"\n", encoding="utf-8")
    assert be.present_dotenv_keys([dotenv]) == {"GEMINI_API_KEY"}


# --- CLI ----------------------------------------------------------------------------------------


def test_main_prints_instructions(capsys: pytest.CaptureFixture[str]) -> None:
    assert be.main(["instructions", "--env", "staging"]) == 0
    assert "com.metacogna.butler.staging" in capsys.readouterr().out


def test_main_rejects_unknown_environment() -> None:
    with pytest.raises(SystemExit):
        be.main(["instructions", "--env", "qa"])


def test_main_check_exit_code(monkeypatch: pytest.MonkeyPatch, tmp_path: pathlib.Path) -> None:
    monkeypatch.setattr(be, "DOTENV_FILES", (tmp_path / ".env",))
    assert be.main(["check", "--env", "development"]) == 0


def test_missing_generated_config_is_explained(monkeypatch: pytest.MonkeyPatch, tmp_path: pathlib.Path,
                                               capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(be, "GENERATED_CONFIG", tmp_path / "absent.json")
    assert be.main(["instructions", "--env", "development"]) == 2
    assert "build_config.py" in capsys.readouterr().err
