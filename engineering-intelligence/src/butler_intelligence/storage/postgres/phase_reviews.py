"""Postgres repository for phase reviews (the phase loop's append-only record)."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

import psycopg
from psycopg.types.json import Jsonb

from ...domain.memory import Authority, Lifecycle, MemoryScope, MemoryType
from ...domain.phase_review import PhaseReview
from ..codec import CodecError, insight_from_json, insight_to_json
from .records import record_params, with_record

PHASE_REVIEW_INSERT = with_record(
    "butler_intel.phase_reviews",
    ("phase", "window_start", "window_end", "metrics", "insights", "candidate_ids", "created_by", "created_at"),
)


def _review(row: Mapping[str, Any]) -> PhaseReview:
    insights = row["insights"]
    if not isinstance(insights, list):
        raise CodecError("phase review insights must be a list")
    return PhaseReview(
        id=row["id"],
        phase=row["phase"],
        window_start=row["window_start"],
        window_end=row["window_end"],
        metrics=tuple(sorted((str(k), float(v)) for k, v in row["metrics"].items())),
        insights=tuple(insight_from_json(i) for i in insights),
        candidate_ids=tuple(row["candidate_ids"]),
        created_by=row["created_by"],
        created_at=row["created_at"],
    )


class PgPhaseReviews:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, r: PhaseReview) -> PhaseReview:
        self._conn.execute(
            PHASE_REVIEW_INSERT,
            {
                **record_params(
                    r.id, MemoryType.SEMANTIC, MemoryScope.SHARED, Authority.DERIVED, Lifecycle.PERMANENT, r.created_at
                ),
                "phase": r.phase,
                "window_start": r.window_start,
                "window_end": r.window_end,
                "metrics": Jsonb(dict(r.metrics)),
                "insights": Jsonb([insight_to_json(i) for i in r.insights]),
                "candidate_ids": list(r.candidate_ids),
                "created_by": r.created_by,
                "created_at": r.created_at,
            },
        )
        return r

    def list(self, phase: str | None = None) -> list[PhaseReview]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.phase_reviews WHERE (%(p)s::text IS NULL OR phase = %(p)s)"
            " ORDER BY created_at, seq",
            {"p": phase},
        ).fetchall()
        return [_review(r) for r in rows]

    def latest(self, phase: str | None = None) -> PhaseReview | None:
        row = self._conn.execute(
            "SELECT * FROM butler_intel.phase_reviews WHERE (%(p)s::text IS NULL OR phase = %(p)s)"
            " ORDER BY created_at DESC, seq DESC LIMIT 1",
            {"p": phase},
        ).fetchone()
        return _review(row) if row else None
