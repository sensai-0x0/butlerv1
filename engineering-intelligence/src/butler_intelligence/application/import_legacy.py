"""Use case: one-shot import of a legacy SQLite store into Postgres, preserving ids and history.

Idempotent by id: rows already present are skipped, so the import can be re-run safely. It
runs in one transaction; any row the database refuses (for example an agent-named reviewer,
which the old store did not check) aborts the whole import with nothing written.
"""

from __future__ import annotations

from collections import Counter
from dataclasses import replace
from pathlib import Path

from ..domain.candidate import CandidateStatus
from ..storage.legacy_sqlite import read_legacy
from . import Workspace
from .memory_links import link_knowledge_provenance


def import_sqlite(ws: Workspace, path: Path) -> dict[str, int]:
    data = read_legacy(path)
    counts: Counter[str] = Counter()
    with ws.store.transaction():
        counts["experiences"] = ws.experiences.add_many(data.experiences)
        fresh_candidates: set[str] = set()
        for c in data.candidates:
            if ws.candidates.get(c.id) is None:
                # Insert as pending, then replay the decision, so the status guard sees a real transition.
                ws.candidates.add(replace(c, status=CandidateStatus.PENDING))
                fresh_candidates.add(c.id)
                counts["candidates"] += 1
        decided = {a.candidate_id for a in data.approvals}
        for a in data.approvals:
            if a.candidate_id in fresh_candidates:
                ws.candidates.record_decision(a)
                counts["approvals"] += 1
        for c in data.candidates:
            if c.id in fresh_candidates and c.status is not CandidateStatus.PENDING and c.id in decided:
                ws.candidates.set_status(c)
        for k in data.knowledge:  # ordered by key, version: a supersedes link always points backwards
            if ws.knowledge.get(k.id) is None:
                ws.knowledge.add(k)
                link_knowledge_provenance(ws, k)
                counts["knowledge"] += 1
        for r in data.reflections:  # idempotent by id in both adapters
            ws.reflections.add(r)
        for e in data.evaluations:
            ws.evaluations.add(e)
    counts["reflections_read"] = len(data.reflections)
    counts["eval_reports_read"] = len(data.evaluations)
    return dict(counts)
