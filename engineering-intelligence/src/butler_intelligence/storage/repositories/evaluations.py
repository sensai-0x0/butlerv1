"""Evaluation report persistence for regression tracking across runs."""

from __future__ import annotations

import json

from ...domain._common import iso
from ...domain.evaluation import EvalReport
from ..database import Database


class EvaluationRepository:
    def __init__(self, db: Database) -> None:
        self._db = db

    def add(self, report: EvalReport) -> EvalReport:
        self._db.conn.execute(
            "INSERT INTO eval_reports (id, dataset, k, metrics, passed, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            (
                report.id,
                report.dataset,
                report.k,
                json.dumps(dict(report.metrics), sort_keys=True),
                int(report.passed),
                iso(report.created_at),
            ),
        )
        return report

    def previous_metrics(self, dataset: str, before_id: str | None = None) -> dict[str, float] | None:
        """Metrics of the most recent stored report for `dataset`, excluding `before_id`."""
        row = self._db.conn.execute(
            "SELECT metrics FROM eval_reports WHERE dataset = ? AND id != ?"
            " ORDER BY created_at DESC, rowid DESC LIMIT 1",
            (dataset, before_id or ""),
        ).fetchone()
        return None if row is None else {k: float(v) for k, v in json.loads(row["metrics"]).items()}
