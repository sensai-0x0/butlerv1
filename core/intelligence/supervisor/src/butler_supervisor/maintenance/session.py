"""Session loop (once per ended session): attach each new session reflection to the memory it bears on.

- A hypothesis whose finding cites the reflection gets `reflection -evidence_for-> memory`.
- Episodic memory written from the reflection (S5) gets `memory -derived_from-> reflection`.
Lifecycle moves stay with the fast loop, which follows the findings S5 updates; this loop records the evidence.
"""

from __future__ import annotations

from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.fast import hypothesis_id
from butler_supervisor.maintenance.maintain import LoopContext
from butler_supervisor.maintenance.queries import ids, memory_from_source, session_reflections_since


def _findings_by_reflection(ctx: LoopContext) -> dict[str, list[str]]:
    cited: dict[str, list[str]] = {}
    for finding_id in ids(ctx.store, "findings", "finding_id"):
        finding = ctx.records.latest(Finding, finding_id)
        for reflection_id in finding.supporting_reflections if finding else ():
            cited.setdefault(reflection_id, []).append(finding_id)
    return cited


def run_session(ctx: LoopContext) -> dict[str, int]:
    reflections = session_reflections_since(ctx.store, ctx.since_us)
    if not reflections:
        return {"sessions": 0, "linked": 0}
    cited = _findings_by_reflection(ctx)
    linked = 0
    for reflection_id in reflections:
        links = [MemoryLink(relation=LinkRelation.EVIDENCE_FOR, source_type=NodeType.REFLECTION,
                            source_id=reflection_id, target_type=NodeType.MEMORY, target_id=hypothesis_id(f))
                 for f in cited.get(reflection_id, ()) if memory_from_source(ctx.store, "finding", f)]
        links += [MemoryLink(relation=LinkRelation.DERIVED_FROM, source_type=NodeType.MEMORY, source_id=m,
                             target_type=NodeType.REFLECTION, target_id=reflection_id)
                  for m in memory_from_source(ctx.store, "reflection", reflection_id)]
        linked += sum(ctx.links.add(link, loop_run_id=ctx.run_id) for link in links)
    return {"sessions": len(reflections), "linked": linked}
