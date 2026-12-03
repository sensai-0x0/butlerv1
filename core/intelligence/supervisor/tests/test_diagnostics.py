"""Supervisor diagnostics (docs/observability.md, phase O1).

Butler.app forwards each stderr line into unified logging only if it matches the runtime's format and
allow-list (RuntimeLogForwarder), so these tests pin both.
"""

from __future__ import annotations

import io
import json
import logging
import re

from butler_supervisor import diagnostics

LINE = re.compile(r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3} (DEBUG|INFO|WARNING|ERROR|CRITICAL) (\{.*\})$")


def _capture(level: int = logging.INFO) -> io.StringIO:
    stream = io.StringIO()
    diagnostics.configure(level=level, stream=stream)
    return stream


def test_lines_match_the_format_butler_forwards() -> None:
    stream = _capture()
    diagnostics.log("serve_start", version="1")
    diagnostics.log("serve_exit", level=logging.WARNING, code="2")
    lines = stream.getvalue().splitlines()
    assert len(lines) == 2
    first, second = (LINE.match(line) for line in lines)
    assert first and first.group(1) == "INFO"
    assert json.loads(first.group(2)) == {"event": "serve_start", "version": "1"}
    assert second and second.group(1) == "WARNING"


def test_only_allow_listed_scalars_are_written() -> None:
    stream = _capture()
    canary = "CANARY-NOT-A-SECRET-7f3a91"
    diagnostics.log("ingest", count=3, prompt=canary, reason={"nested": canary}, model="m" * 65)
    out = stream.getvalue()
    assert canary not in out
    assert json.loads(LINE.match(out.strip()).group(2)) == {"event": "ingest", "count": 3}


def test_reconfiguring_replaces_the_handler_rather_than_duplicating() -> None:
    _capture()
    stream = _capture()
    diagnostics.log("serve_start")
    assert len(stream.getvalue().splitlines()) == 1


def test_level_filters_debug() -> None:
    stream = _capture(level=logging.INFO)
    diagnostics.log("noise", level=logging.DEBUG)
    assert stream.getvalue() == ""
