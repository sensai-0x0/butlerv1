"""P3.6 process hardening (in a child process, so this test run keeps its own limits) and the
developer Keychain helper (with a stubbed `security` runner; the real Keychain is never touched)."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

from butler_runtime.dev_call import main as dev_main
from butler_runtime.dev_keychain import ACCOUNTS, SERVICE, KeychainLookupError, keychain_credentials, keychain_secret

SRC = Path(__file__).resolve().parents[1] / "src"
CHILD = """
import json, os, resource, sys
from butler_runtime.hardening import harden_process
report = harden_process()
open_fds = sorted(int(fd) for fd in os.listdir("/dev/fd") if int(fd) > 2)
mask = os.umask(0); os.umask(mask)
print(json.dumps({"closed": report.closed_fds, "core": resource.getrlimit(resource.RLIMIT_CORE)[0],
                  "nofile": resource.getrlimit(resource.RLIMIT_NOFILE)[0], "umask": mask, "open": open_fds}))
"""


def test_hardening_closes_inherited_fds_and_disables_core_dumps(tmp_path: Path) -> None:
    leaked = (tmp_path / "leak").open("w")  # an fd the child would otherwise inherit
    try:
        out = subprocess.run(
            [sys.executable, "-c", CHILD], pass_fds=(leaked.fileno(),), capture_output=True, text=True,
            env={"PATH": os.environ.get("PATH", ""), "PYTHONPATH": str(SRC)}, check=True, timeout=60,
        )
    finally:
        leaked.close()
    report = json.loads(out.stdout.strip().splitlines()[-1])
    assert report["closed"] >= 1
    assert report["core"] == 0
    assert report["nofile"] <= 256
    assert report["umask"] == 0o077
    assert all(fd <= 3 for fd in report["open"])  # at most the fd listdir itself opened


def runner_returning(code: int, stdout: str):
    calls: list[list[str]] = []

    def run(args, **_):
        calls.append(args)
        return SimpleNamespace(returncode=code, stdout=stdout)

    return run, calls


def test_keychain_secret_reads_the_named_account() -> None:
    run, calls = runner_returning(0, "placeholder-value\n")
    assert keychain_secret("langsmith", runner=run) == "placeholder-value"
    assert calls == [["/usr/bin/security", "find-generic-password", "-s", SERVICE, "-a", ACCOUNTS["langsmith"], "-w"]]


@pytest.mark.parametrize(("name", "code", "stdout"),
                         [("anthropic", 44, ""), ("anthropic", 0, "  "), ("openai", 0, "x")])
def test_keychain_secret_failures_explain_how_to_store(name: str, code: int, stdout: str) -> None:
    run, _ = runner_returning(code, stdout)
    with pytest.raises(KeychainLookupError) as info:
        keychain_secret(name, runner=run)
    assert "security add-generic-password" in str(info.value) or "no Keychain account" in str(info.value)


async def test_keychain_credentials_supplier(monkeypatch: pytest.MonkeyPatch) -> None:
    import butler_runtime.dev_keychain as module

    monkeypatch.setattr(module, "keychain_secret", lambda name: f"value-for-{name}")
    assert await keychain_credentials("anthropic") == "value-for-anthropic"


def test_dev_call_reports_missing_keychain_item(monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture) -> None:
    import butler_runtime.dev_call as module

    def missing(name: str) -> str:
        raise KeychainLookupError("no Keychain item; store it with security add-generic-password ...")

    monkeypatch.setattr(module, "keychain_secret", missing)
    assert dev_main(["hello"]) == 2
    assert "security add-generic-password" in capsys.readouterr().err
