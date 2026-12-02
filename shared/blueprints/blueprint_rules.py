"""Semantic rules for Goal Blueprints that JSON Schema cannot express.

Mirrored in Swift by `GoalBlueprintValidator` (core/macos/Sources/ButlerCore/Goals). Both run over
shared/schemas/fixtures/goal-blueprint/invalid-semantic, so the two stay in step.
Pure standard library: no I/O, no third-party imports.
"""
from __future__ import annotations

from collections.abc import Iterable


def _duplicates(ids: Iterable[str]) -> list[str]:
    seen: set[str] = set()
    dupes: list[str] = []
    for item in ids:
        if item in seen and item not in dupes:
            dupes.append(item)
        seen.add(item)
    return dupes


def _check_unique_ids(bp: dict) -> list[str]:
    errors: list[str] = []
    stages = bp["stages"]
    groups = {
        "question": [q["id"] for q in bp["discovery"]],
        "document": [d["id"] for d in bp["documents"]],
        "stage": [s["id"] for s in stages],
        "task": [t["id"] for s in stages for t in s["tasks"]],
    }
    for label, ids in groups.items():
        errors += [f"duplicate {label} id '{i}'" for i in _duplicates(ids)]
    for doc in bp["documents"]:
        errors += [f"duplicate section id '{i}' in document '{doc['id']}'"
                   for i in _duplicates(s["id"] for s in doc["sections"])]
    return errors


def _check_questions(bp: dict) -> list[str]:
    errors: list[str] = []
    for q in bp["discovery"]:
        has_choices = "choices" in q
        if q["kind"] == "choice" and not has_choices:
            errors.append(f"choice question '{q['id']}' has no choices")
        if q["kind"] != "choice" and has_choices:
            errors.append(f"question '{q['id']}' has choices but is not a choice question")
    return errors


def _check_dependencies(bp: dict) -> list[str]:
    stage_ids = {s["id"] for s in bp["stages"]}
    errors: list[str] = []
    for s in bp["stages"]:
        for dep in s["dependsOn"]:
            if dep == s["id"]:
                errors.append(f"stage '{s['id']}' depends on itself")
            elif dep not in stage_ids:
                errors.append(f"stage '{s['id']}' depends on unknown stage '{dep}'")
    return errors


def find_cycle(stages: list[dict]) -> list[str] | None:
    """Return the stage ids of one dependency cycle, or None when the graph is acyclic."""
    deps = {s["id"]: [d for d in s["dependsOn"] if d != s["id"]] for s in stages}
    state: dict[str, int] = {}  # 1 = on the current path, 2 = done

    def visit(node: str, path: list[str]) -> list[str] | None:
        state[node] = 1
        for nxt in deps.get(node, []):
            if nxt not in deps:
                continue
            if state.get(nxt) == 1:
                return path[path.index(nxt):] + [nxt] if nxt in path else [node, nxt]
            if state.get(nxt) is None:
                found = visit(nxt, path + [nxt])
                if found:
                    return found
        state[node] = 2
        return None

    for sid in deps:
        if state.get(sid) is None:
            found = visit(sid, [sid])
            if found:
                return found
    return None


def ancestors(stages: list[dict]) -> dict[str, set[str]]:
    """Transitive upstream stages for each stage. Assumes the graph is acyclic."""
    deps = {s["id"]: set(s["dependsOn"]) for s in stages}
    memo: dict[str, set[str]] = {}

    def up(sid: str) -> set[str]:
        if sid not in memo:
            memo[sid] = set()
            result: set[str] = set()
            for d in deps.get(sid, set()):
                if d in deps and d != sid:
                    result |= {d} | up(d)
            memo[sid] = result
        return memo[sid]

    return {sid: up(sid) for sid in deps}


def _producers(bp: dict) -> dict[str, list[str]]:
    producers: dict[str, list[str]] = {d["id"]: [] for d in bp["documents"]}
    for s in bp["stages"]:
        for out in s["outputs"]:
            producers.setdefault(out, []).append(s["id"])
    return producers


def _check_outputs(bp: dict) -> list[str]:
    declared = {d["id"] for d in bp["documents"]}
    errors: list[str] = []
    for doc_id, stages in _producers(bp).items():
        if doc_id not in declared:
            errors += [f"stage '{s}' outputs undeclared document '{doc_id}'" for s in stages]
        elif not stages:
            errors.append(f"document '{doc_id}' is never produced")
        elif len(stages) > 1:
            errors.append(f"document '{doc_id}' is produced by more than one stage: {', '.join(stages)}")
    return errors


def _check_inputs(bp: dict) -> list[str]:
    questions = {q["id"] for q in bp["discovery"]}
    producers = _producers(bp)
    upstream = ancestors(bp["stages"])
    errors: list[str] = []
    for s in bp["stages"]:
        for t in s["tasks"]:
            for ref in t["inputs"]:
                kind, _, ident = ref.partition(":")
                if kind == "answer" and ident not in questions:
                    errors.append(f"task '{t['id']}' reads unknown answer '{ident}'")
                if kind == "document":
                    made_by = producers.get(ident, [])
                    if not any(p in upstream.get(s["id"], set()) for p in made_by):
                        errors.append(f"task '{t['id']}' reads document '{ident}' that no upstream stage produces")
    return errors


def _check_conditions(bp: dict) -> list[str]:
    questions = {q["id"]: q for q in bp["discovery"]}
    errors: list[str] = []
    for s in bp["stages"]:
        cond = s.get("when")
        if not cond:
            continue
        q = questions.get(cond["answer"])
        if q is None:
            errors.append(f"stage '{s['id']}' condition reads unknown answer '{cond['answer']}'")
        elif q["kind"] != "choice":
            errors.append(f"stage '{s['id']}' condition reads '{q['id']}', which is not a choice question")
        else:
            bad = [v for v in cond["in"] if v not in q.get("choices", [])]
            errors += [f"stage '{s['id']}' condition value '{v}' is not a choice of '{q['id']}'" for v in bad]
    return errors


def semantic_errors(bp: dict) -> list[str]:
    """All semantic problems in a schema-valid blueprint. Empty means valid."""
    errors = _check_unique_ids(bp) + _check_questions(bp) + _check_dependencies(bp)
    cycle = find_cycle(bp["stages"])
    if cycle:
        errors.append("stage dependency cycle: " + " -> ".join(cycle))
        return errors  # ancestry is undefined on a cyclic graph
    return errors + _check_outputs(bp) + _check_inputs(bp) + _check_conditions(bp)
