from pathlib import Path

import pytest

from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.ingestion import git_events, test_results

JUNIT = """<testsuite>
  <testcase classname="a" name="ok"/>
  <testcase classname="a" name="bad"><failure>boom</failure></testcase>
  <testcase classname="b" name="err"><error/></testcase>
  <testcase classname="b" name="skip"><skipped/></testcase>
</testsuite>"""


def test_parse_junit() -> None:
    s = test_results.parse_junit(JUNIT, "unit")
    assert (s.passed, s.failed, s.skipped, s.status) == (1, 2, 1, "failed")
    assert s.failing_ids == ("a::bad", "b::err")
    exp = test_results.to_experience(s, "s1")
    assert exp.kind is ExperienceKind.TEST_RESULT and exp.attr("failing") == "a::bad,b::err"


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("3 failed, 10 passed, 1 skipped", (10, 3, 1)),
        ("Tests  12 passed (12)", (12, 0, 0)),
        ("1 passed, 2 errors", (1, 2, 0)),
    ],
)
def test_parse_summary_line(text: str, expected: tuple[int, int, int]) -> None:
    s = test_results.parse_summary_line(text, "suite")
    assert s is not None and (s.passed, s.failed, s.skipped) == expected


def test_parse_summary_line_none_and_command_detection() -> None:
    assert test_results.parse_summary_line("no counts here", "x") is None
    assert test_results.looks_like_test_command("bunx vitest run src/a.test.ts")
    assert test_results.looks_like_test_command("swift test --package-path core/macos")
    assert not test_results.looks_like_test_command("git status")


def test_git_log_parsing_and_experience(tmp_path: Path) -> None:
    raw = (
        f"{git_events.RECORD_SEP}abcdef1234567890{git_events.FIELD_SEP}feat: add cursor\n\n"
        "core/chrome/src/a.ts\ncore/chrome/src/b.ts\nREADME.md\n"
        f"{git_events.RECORD_SEP}1111111111111{git_events.FIELD_SEP}fix: mail a@b.io\n"
    )
    commits = git_events.recent_commits(tmp_path, runner=lambda args, cwd: raw)
    assert [c.sha for c in commits] == ["abcdef123456", "111111111111"]
    assert commits[0].areas == ("core/chrome", "README.md")
    exp = git_events.to_experience(commits[1], "s1")
    assert "a@b.io" not in exp.summary and exp.attr("sha") == "111111111111"


def test_experience_validation() -> None:
    with pytest.raises(ValueError):
        Experience(session_id="", kind=ExperienceKind.STOP, summary="x", source="t")
    with pytest.raises(ValueError):
        Experience(session_id="s", kind=ExperienceKind.STOP, summary="x" * 300, source="t")
