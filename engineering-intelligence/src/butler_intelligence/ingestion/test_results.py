"""Parse test outcomes (JUnit XML, pytest/vitest/swift summaries) into Experiences."""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass

from ..domain._common import freeze_attributes
from ..domain.experience import Experience, ExperienceKind
from .redaction import redact

SOURCE = "tests"
MAX_FAILING_IDS = 10

TEST_COMMAND_RE = re.compile(
    r"\b(pytest|vitest|jest|playwright|swift\s+test|xcodebuild\b.*\btest|bun\s+(run\s+)?test|"
    r"test:e2e|go\s+test|cargo\s+test)\b"
)
COUNT_RE = re.compile(r"(\d+)\s+(passed|failed|skipped|errors?)\b", re.IGNORECASE)


@dataclass(frozen=True, slots=True)
class TestSummary:
    suite: str
    passed: int
    failed: int
    skipped: int
    failing_ids: tuple[str, ...] = ()

    @property
    def status(self) -> str:
        return "failed" if self.failed else "passed"


def looks_like_test_command(command: str) -> bool:
    return bool(TEST_COMMAND_RE.search(command))


def parse_summary_line(text: str, suite: str) -> TestSummary | None:
    """Parse '3 failed, 10 passed, 1 skipped'-style counts from runner output."""
    counts = {"passed": 0, "failed": 0, "skipped": 0}
    found = False
    for number, label in COUNT_RE.findall(text):
        key = "failed" if label.lower().startswith("error") else label.lower()
        counts[key] += int(number)
        found = True
    return TestSummary(suite, counts["passed"], counts["failed"], counts["skipped"]) if found else None


def parse_junit(xml_text: str, suite: str) -> TestSummary:
    root = ET.fromstring(xml_text)
    cases = root.iter("testcase")
    passed = failed = skipped = 0
    failing: list[str] = []
    for case in cases:
        name = f"{case.get('classname', '')}::{case.get('name', '')}".strip(":")
        if case.find("failure") is not None or case.find("error") is not None:
            failed += 1
            failing.append(name)
        elif case.find("skipped") is not None:
            skipped += 1
        else:
            passed += 1
    return TestSummary(suite, passed, failed, skipped, tuple(failing[:MAX_FAILING_IDS]))


def to_experience(summary: TestSummary, session_id: str) -> Experience:
    text = f"{summary.suite}: {summary.passed} passed, {summary.failed} failed, {summary.skipped} skipped"
    return Experience(
        session_id=session_id,
        kind=ExperienceKind.TEST_RESULT,
        summary=redact(text, max_chars=200),
        source=SOURCE,
        attributes=freeze_attributes(
            {
                "suite": summary.suite,
                "status": summary.status,
                "passed": summary.passed,
                "failed": summary.failed,
                "skipped": summary.skipped,
                "failing": ",".join(redact(i, max_chars=80) for i in summary.failing_ids) or None,
            }
        ),
    )
