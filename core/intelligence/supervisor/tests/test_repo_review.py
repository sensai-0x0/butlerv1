"""S8: the repository review (deterministic, writes proposals only) and the CLI views and developer actions."""

from __future__ import annotations

import base64
import io
import json
import os
import subprocess
from pathlib import Path

import pytest

from butler_supervisor import cli, repo_review
from butler_supervisor.evaluation import reflection_eval
from butler_supervisor.storage.database import open_store
from test_proposals import saved


def git(root: Path, *args: str) -> str:
    env = os.environ | {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid", "GIT_COMMITTER_NAME": "t",
                        "GIT_COMMITTER_EMAIL": "t@example.invalid"}
    return subprocess.run(["git", *args], cwd=root, env=env, capture_output=True, text=True, check=True).stdout


def write(root: Path, path: str, text: str) -> None:
    target = root / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(text, encoding="utf-8")


@pytest.fixture
def repo(tmp_path: Path) -> tuple[Path, str]:
    root = tmp_path / "repo"
    root.mkdir()
    git(root, "init", "-q", "-b", "main")
    write(root, f"{repo_review.PROMPTS}/chat-v1.md", "Be helpful.\n")
    write(root, f"{repo_review.PROMPTS}/plan-v1.md", "Plan.\n")
    write(root, repo_review.RUNTIME_EVALS, 'CASES = [{"modelProfile": "chat.default"}]\n')
    write(root, f"{repo_review.ADR_DIR}/0001-first.md", "# ADR-0001\n")
    write(root, f"{repo_review.ADR_DIR}/0002-second.md", "# ADR-0002\n")
    write(root, f"{repo_review.ADR_DIR}/README.md", "- 0001 first\n")
    git(root, "add", "-A")
    git(root, "commit", "-q", "-m", "base")
    base = git(root, "rev-parse", "HEAD").strip()
    write(root, f"{repo_review.PROMPTS}/chat-v1.md", "Be very helpful.\n")  # edited in place
    write(root, f"{repo_review.PROMPTS}/plan-v2.md", "Plan better.\n")  # a new version: fine
    write(root, "shared/schemas/Thing.schema.json", "{}\n")  # no fixture alongside
    write(root, "docs/notes.md", "See ADR-0001 and ADR-0099.\n")
    write(root, "pkg/tests/test_x.py", "# ADR-0777 is test data\n")
    git(root, "add", "-A")
    git(root, "commit", "-q", "-m", "change")
    return root, base


def test_review_finds_what_a_person_should_decide(repo: tuple[Path, str]) -> None:
    root, base = repo
    findings = repo_review.review(root, base, run_evals=False)
    checks = {(f.check, f.path) for f in findings}
    assert ("prompt_edited_in_place", f"{repo_review.PROMPTS}/chat-v1.md") in checks
    assert ("schema_without_fixtures", "shared/schemas/Thing.schema.json") in checks
    assert ("adr_missing", "docs/notes.md") in checks
    assert not any("ADR-0777" in f.proposal for f in findings)  # tests may cite made-up ADRs
    assert ("adr_unindexed", f"{repo_review.ADR_DIR}/README.md") in checks
    assert ("prompt_family_without_eval", f"{repo_review.PROMPTS}/plan-v*.md") in checks
    assert not any(f.check == "prompt_edited_in_place" and "plan" in f.path for f in findings)
    assert [f.severity for f in findings] == sorted((f.severity for f in findings),
                                                    key={"problem": 0, "warning": 1, "info": 2}.get)
    edited = next(f for f in findings if f.check == "prompt_edited_in_place")
    assert "chat-v2.md" in edited.proposal
    assert repo_review.review(root, None, run_evals=False)  # whole-repo checks still run without a base


def test_fixtures_quiet_the_schema_check(repo: tuple[Path, str]) -> None:
    root, base = repo
    write(root, "shared/schemas/fixtures/thing/valid/a.json", "{}\n")
    git(root, "add", "-A")
    git(root, "commit", "-q", "-m", "fixtures")
    assert not any(f.check == "schema_without_fixtures" for f in repo_review.review(root, base, run_evals=False))


def test_report_and_eval_regressions(repo: tuple[Path, str], tmp_path: Path,
                                     monkeypatch: pytest.MonkeyPatch) -> None:
    root, base = repo
    monkeypatch.setattr(reflection_eval, "run", lambda: {"passed": False, "threshold": 1.0,
                                                         "scores": {"grounding": 0.8, "labels": 1.0}})
    findings = repo_review.review(root, base)
    assert findings[0].check == "eval_regression" and "grounding 0.80" in findings[0].proposal
    out = tmp_path / "report"
    repo_review.write_report(findings, base, out)
    report = json.loads((out / "review.json").read_text())
    assert report["counts"]["problem"] >= 2 and report["base"] == base
    assert "Nothing here changes the repository" in (out / "review.md").read_text()
    assert repo_review.changed_files(root, "no-such-ref") == []


def test_cli_review_never_fails_a_push(repo: tuple[Path, str], tmp_path: Path,
                                       capsys: pytest.CaptureFixture) -> None:
    root, base = repo
    assert cli.main(["review", "--repo", str(root), "--base", base, "--no-evals", "--out", str(tmp_path / "r")]) == 0
    assert json.loads(capsys.readouterr().out)["counts"]["problem"] >= 1
    assert (tmp_path / "r" / "review.md").is_file()


def test_cli_views_and_developer_actions(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                        capsys: pytest.CaptureFixture) -> None:
    key = os.urandom(32)
    directory = tmp_path / "dev-store"
    store = open_store(directory, key, "ws-local")
    saved(store, "sources_not_cited")
    store.close()

    def run(*args: str, store_name: str = "dev") -> tuple[int, dict]:
        monkeypatch.setattr("sys.stdin", io.StringIO(base64.b64encode(key).decode() + "\n"))
        code = cli.main(["--store", store_name, "--dir", str(directory), "--key-from", "stdin", *args])
        captured = capsys.readouterr()
        return code, json.loads(captured.out) if captured.out.strip() else {"stderr": captured.err}

    code, findings = run("findings")
    assert code == 0 and findings["findings"][0]["status"] == "substantiated"
    assert run("proposals")[1] == {"proposals": []}
    assert run("reflect", "sess-none")[1]["deferred_reason"] == "no_events"
    assert run("events")[1] == {"counts": {}, "latest": []}
    assert run("proposal", "prp-missing")[0] == 1
    assert run("experiment", "prp-missing")[0] == 1
    code, refused = run("reflect", "sess-none", store_name="app")
    assert code == 2 and "read-only" in refused["stderr"]
