"""Load evaluation datasets from JSONL. One case per line:

{"id": "chrome-perms", "query": "which MV3 permissions are allowed",
 "expected": ["rule/mv3-permissions"], "path": "core/chrome/"}
"""

from __future__ import annotations

import json
from pathlib import Path

from ..domain.evaluation import EvalCase

MAX_CASES = 1_000


class DatasetError(ValueError):
    pass


def parse_case(data: object, line_no: int) -> EvalCase:
    if not isinstance(data, dict):
        raise DatasetError(f"line {line_no}: expected an object")
    case_id, query, expected = data.get("id"), data.get("query"), data.get("expected")
    if not isinstance(case_id, str) or not case_id:
        raise DatasetError(f"line {line_no}: 'id' must be a non-empty string")
    if not isinstance(query, str) or not query.strip():
        raise DatasetError(f"line {line_no}: 'query' must be a non-empty string")
    if not isinstance(expected, list) or not all(isinstance(k, str) for k in expected):
        raise DatasetError(f"line {line_no}: 'expected' must be a list of knowledge keys")
    path = data.get("path", "")
    if not isinstance(path, str):
        raise DatasetError(f"line {line_no}: 'path' must be a string")
    return EvalCase(id=case_id, query=query, expected_keys=tuple(expected), path=path)


def load_dataset(path: Path) -> list[EvalCase]:
    cases: list[EvalCase] = []
    seen: set[str] = set()
    for line_no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        try:
            data = json.loads(line)
        except json.JSONDecodeError as exc:
            raise DatasetError(f"line {line_no}: invalid JSON ({exc.msg})") from exc
        case = parse_case(data, line_no)
        if case.id in seen:
            raise DatasetError(f"line {line_no}: duplicate case id {case.id!r}")
        seen.add(case.id)
        cases.append(case)
        if len(cases) > MAX_CASES:
            raise DatasetError(f"dataset exceeds {MAX_CASES} cases")
    return cases
