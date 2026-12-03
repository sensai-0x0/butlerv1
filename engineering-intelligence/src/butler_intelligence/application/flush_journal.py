"""Use case: the outbox worker. Moves working memory into the episodic tier and reflects.

Run by `butler-intel flush`, which hooks start detached at session end and pre-compact.
Every step is idempotent, so a crash or a second worker only repeats harmless work:
experiences insert with ON CONFLICT DO NOTHING, candidate proposals deduplicate by fingerprint,
and a journal is deleted only after its ended session was flushed and reflected.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import timedelta

from ..domain.memory import LOOPS, MemoryTier
from ..domain.task import OPEN
from ..governance.policy import EXPERIENCE_RETENTION_DAYS
from ..retrieval.norm_ranking import AUTHORITATIVE
from ..storage.journal import SessionJournal
from ..storage.snapshot import write_snapshot
from . import Workspace
from .conflicts import annotate
from .project_tasks import maintain_tasks, project_session_tasks
from .reflect_session import reflect


@dataclass(frozen=True, slots=True)
class FlushResult:
    sessions: int
    inserted: int
    reflected: int
    journals_removed: int
    experiences_pruned: int
    journals_pruned: int
    snapshot_items: int
    tasks_updated: int = 0
    tasks_abandoned: int = 0
    tasks_expired: int = 0


def export_snapshot(ws: Workspace) -> int:
    """Refresh the hook-readable copy of approved knowledge. Returns the number of items."""
    active = ws.knowledge.active()
    return write_snapshot(
        ws.config.snapshot_path,
        active,
        pending_candidates=len(ws.candidates.list()),
        generated_at=ws.clock(),
        open_tasks=ws.store.tasks.list(OPEN),
        norms=[n for n in ws.store.normative.list() if n.status in AUTHORITATIVE],
        annotations=annotate(ws, active),
    )


def flush(
    ws: Workspace,
    journal: SessionJournal,
    session_id: str | None = None,
    checkpoint: bool = False,
    retention_days: int = EXPERIENCE_RETENTION_DAYS,
) -> FlushResult:
    """Flush one session (or every journal). `checkpoint` reflects a live session without proposing."""
    infos = [i for i in journal.journals() if session_id is None or i.session_id == session_id]
    inserted = reflected = removed = tasks_updated = 0
    for info in infos:
        experiences = journal.for_session(info.session_id)
        inserted += ws.experiences.add_many(experiences)
        tasks_updated += project_session_tasks(ws, experiences, info.ended)
        if info.ended:
            reflect(ws, info.session_id, propose_candidates=True)
            journal.remove(info.session_id)
            reflected += 1
            removed += 1
        elif checkpoint and info.session_id == session_id:
            reflect(ws, info.session_id, propose_candidates=False)
            reflected += 1
    cutoff = ws.clock() - timedelta(days=retention_days)
    tasks_abandoned, tasks_expired = maintain_tasks(ws, retention_days)
    return FlushResult(
        sessions=len(infos),
        inserted=inserted,
        reflected=reflected,
        journals_removed=removed,
        experiences_pruned=ws.experiences.prune_before(cutoff),
        journals_pruned=journal.prune_before(cutoff),
        snapshot_items=export_snapshot(ws),
        tasks_updated=tasks_updated,
        tasks_abandoned=tasks_abandoned,
        tasks_expired=tasks_expired,
    )


def memory_overview(ws: Workspace, journal: SessionJournal) -> dict[str, object]:
    """Counts for every tier of the hierarchy, working memory included."""
    journals = journal.journals()
    working = {
        "journals": len(journals),
        "ended_unflushed": sum(1 for j in journals if j.ended),
        "open_tasks": len(ws.store.tasks.list(OPEN)),
    }
    tiers = {tier.value: counts for tier, counts in ws.store.tier_counts().items()}
    loops = {
        loop.value: {"cadence": spec.cadence, "trigger": spec.trigger, "purpose": spec.purpose}
        for loop, spec in LOOPS.items()
    }
    return {"backend": ws.store.describe(), "loops": loops, "tiers": {MemoryTier.WORKING.value: working, **tiers}}
