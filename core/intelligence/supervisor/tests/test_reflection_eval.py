"""The supervisor_reflection eval passes as shipped and catches each kind of regression it is meant to catch."""

from __future__ import annotations

import copy
from pathlib import Path

import pytest

from butler_supervisor.evaluation import reflection_eval as ev


def test_suite_passes_every_gate(capsys: pytest.CaptureFixture) -> None:
    assert ev.main() == 0
    assert '"passed": true' in capsys.readouterr().out
    assert len(ev.load_cases()) >= 5


def run(case: dict, tmp_path: Path) -> ev.CaseResult:
    directory = tmp_path / "store"
    directory.mkdir(mode=0o700, parents=True)
    return ev.run_case(case, directory)


def test_each_gate_can_fail(tmp_path: Path) -> None:
    cases = {c["id"]: c for c in ev.load_cases()}
    wrong = copy.deepcopy(cases["uncited-memory-and-retries"])
    wrong["expect"]["fired"] = ["call_failures"]
    wrong["expect"]["labels"]["Prefer citing retrieved semantic memory."] = "inferred"  # lessons never stay inferred
    result = run(wrong, tmp_path / "a")
    assert not result.detection and not result.labels and result.grounding and len(result.problems) == 2

    leaky = copy.deepcopy(cases["free-text-is-refused"])
    leaky["expect"]["dead_lettered"] = 0
    assert not run(leaky, tmp_path / "b").privacy

    deferred = copy.deepcopy(cases["quiet-session"])
    deferred["events"] = []
    result = run(deferred, tmp_path / "c")
    assert not any((result.detection, result.grounding, result.labels, result.privacy))


def test_signing_key_id_is_sha256_of_the_raw_public_key() -> None:
    from butler_supervisor.domain.governance import signing_key_id

    # The same vector pins SupervisorApprovalKey.keyID in Swift.
    assert signing_key_id(b"\x02" * 32) == "75877bb41d393b5fb8455ce60ecd8dda001d06316496b14dfa7f895656eeca4a"
    with pytest.raises(ValueError):
        signing_key_id(b"\x02" * 31)
