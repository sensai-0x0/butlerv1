"""Load evaluation datasets from JSONL. One case per line:

{"id": "chrome-perms", "query": "which MV3 permissions are allowed",
 "expected": ["rule/mv3-permissions"], "path": "core/chrome/"}
"""

from __future__ import annotations

import json
from collections.abc import Callable
from pathlib import Path

from ..domain.evaluation import EvalCase
from ..domain.memory_eval import CATEGORIES, MemoryEvalCase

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


def _load_jsonl[T](path: Path, parse: Callable[[object, int], T]) -> list[T]:
    cases: list[T] = []
    seen: set[str] = set()
    for line_no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        try:
            data = json.loads(line)
        except json.JSONDecodeError as exc:
            raise DatasetError(f"line {line_no}: invalid JSON ({exc.msg})") from exc
        case = parse(data, line_no)
        case_id = case.id  # type: ignore[attr-defined]
        if case_id in seen:
            raise DatasetError(f"line {line_no}: duplicate case id {case_id!r}")
        seen.add(case_id)
        cases.append(case)
        if len(cases) > MAX_CASES:
            raise DatasetError(f"dataset exceeds {MAX_CASES} cases")
    return cases


def load_dataset(path: Path) -> list[EvalCase]:
    return _load_jsonl(path, parse_case)


def _refs(data: dict, name: str, line_no: int) -> tuple[str, ...]:
    value = data.get(name, [])
    if not isinstance(value, list) or not all(isinstance(v, str) and v for v in value):
        raise DatasetError(f"line {line_no}: '{name}' must be a list of non-empty strings")
    return tuple(value)


def parse_memory_case(data: object, line_no: int) -> MemoryEvalCase:
    """{"id", "category", "query", "path"?, "agent"?, "required"?, "forbidden"?, "warnings"?: {key: text}}"""
    if not isinstance(data, dict):
        raise DatasetError(f"line {line_no}: expected an object")
    case_id, category, query = data.get("id"), data.get("category"), data.get("query")
    if not isinstance(case_id, str) or not case_id:
        raise DatasetError(f"line {line_no}: 'id' must be a non-empty string")
    if category not in CATEGORIES:
        raise DatasetError(f"line {line_no}: 'category' must be one of {', '.join(sorted(CATEGORIES))}")
    if not isinstance(query, str) or not query.strip():
        raise DatasetError(f"line {line_no}: 'query' must be a non-empty string")
    path, agent, warnings = data.get("path", ""), data.get("agent"), data.get("warnings", {})
    if not isinstance(path, str):
        raise DatasetError(f"line {line_no}: 'path' must be a string")
    if agent is not None and not isinstance(agent, str):
        raise DatasetError(f"line {line_no}: 'agent' must be a string")
    if not isinstance(warnings, dict) or not all(isinstance(v, str) and v for v in warnings.values()):
        raise DatasetError(f"line {line_no}: 'warnings' must map knowledge keys to note text")
    case = MemoryEvalCase(
        id=case_id,
        category=category,
        query=query,
        path=path,
        agent=agent,
        required=_refs(data, "required", line_no),
        forbidden=_refs(data, "forbidden", line_no),
        warnings=tuple((str(k), v) for k, v in warnings.items()),
    )
    if not (case.required or case.forbidden or case.warnings):
        raise DatasetError(f"line {line_no}: a case needs at least one expectation (required, forbidden, warnings)")
    return case


def load_memory_dataset(path: Path) -> list[MemoryEvalCase]:
    return _load_jsonl(path, parse_memory_case)
