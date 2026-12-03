"""`butler-supervisor` views and developer actions (S8): events, findings, proposals, reflect, experiment, review.

Views are read-only and work on both stores. `reflect` and `experiment` write, so they run on the developer store
only (the CLI refuses them on Butler.app's). There is deliberately no approve, promote or roll back here: those
happen only in Butler.app, after Touch ID.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

from sqlalchemy import func, select

from butler_supervisor.application.experiments import ExperimentError
from butler_supervisor.application.improve import Improver
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import Reflector
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.repo_review import review, write_report
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

STORE_COMMANDS = frozenset({"events", "findings", "proposals", "proposal", "reflect", "experiment"})
WRITES = frozenset({"reflect", "experiment"})


def add_commands(sub: Any) -> None:
    events = sub.add_parser("events", help="event counts by type and the latest events (shape only)")
    events.add_argument("--limit", type=int, default=20)
    sub.add_parser("findings", help="findings, latest revision of each")
    proposals = sub.add_parser("proposals", help="improvement proposals, latest revision of each")
    proposals.add_argument("--status")
    show = sub.add_parser("proposal", help="one proposal with its findings and experiments")
    show.add_argument("proposal_id")
    reflect = sub.add_parser("reflect", help="reflect on one session from the deterministic checks (no model)")
    reflect.add_argument("session_id")
    experiment = sub.add_parser("experiment", help="replay a bundle proposal against its baseline")
    experiment.add_argument("proposal_id")
    rev = sub.add_parser("review", help="repository review: deterministic architecture checks (never fails)")
    rev.add_argument("--base", help="git ref to compare with, e.g. origin/main")
    rev.add_argument("--repo", type=Path, default=Path.cwd(), help="repository root")
    rev.add_argument("--out", type=Path, help="write review.json and review.md here")
    rev.add_argument("--no-evals", action="store_true", help="skip the eval-regression check")


def run_review(args: argparse.Namespace) -> dict[str, Any]:
    findings = review(args.repo, args.base, run_evals=not args.no_evals)
    if args.out:
        write_report(findings, args.base, args.out)
    return {"base": args.base, "findings": [f.__dict__ for f in findings],
            "counts": {s: sum(f.severity == s for f in findings) for s in ("problem", "warning", "info")}}


def _latest(store: Store, table_name: str, key: str) -> list[str]:
    table = TABLES[table_name]
    with store.engine.connect() as connection:
        return list(connection.execute(select(table.c[key]).group_by(table.c[key])
                                       .order_by(func.max(table.c.created_at_us).desc())).scalars())


def run_store_command(args: argparse.Namespace, store: Store) -> tuple[dict[str, Any], int]:
    records = RecordStore(store)
    match args.command:
        case "events":
            table = TABLES["supervisor_events"]
            with store.engine.connect() as connection:
                counts = dict(connection.execute(select(table.c.event_type, func.count())
                                                 .group_by(table.c.event_type)).all())
                latest = connection.execute(select(table.c.event_type, table.c.occurred_at_us, table.c.correlation_id)
                                            .order_by(table.c.occurred_at_us.desc())
                                            .limit(max(1, min(args.limit, 500)))).all()
            return {"counts": counts, "latest": [{"type": t, "at": from_us(at).isoformat(), "case": c}
                                                 for t, at, c in latest]}, 0
        case "findings":
            found = [f for i in _latest(store, "findings", "finding_id") if (f := records.latest(Finding, i))]
            return {"findings": [{"id": f.finding_id, "title": f.title, "category": f.category, "status": f.status,
                                  "epistemic_status": f.epistemic_status.value, "confidence": f.confidence,
                                  "sessions": len(f.supporting_reflections)} for f in found]}, 0
        case "proposals":
            book = Improver(store, SupervisorPolicy(), "observe").proposals
            return {"proposals": [{"id": p.proposal_id, "title": p.title, "class": p.approval_class,
                                   "status": p.status, "version": p.version}
                                  for p in book.all_latest(args.status)]}, 0
        case "proposal":
            improver = Improver(store, SupervisorPolicy(), "observe")
            proposal = improver.proposals.latest(args.proposal_id)
            if proposal is None:
                return {"error": "no such proposal"}, 1
            from butler_supervisor.application.experiments import ExperimentRunner

            runs = ExperimentRunner(store, records).history(proposal.proposal_id)
            return {"proposal": proposal.model_dump(mode="json"),
                    "experiments": [r.model_dump(mode="json") for r in runs]}, 0
        case "reflect":
            outcome = Reflector(store, SupervisorPolicy(), "reflect", None).reflect(args.session_id)
            return outcome.result.model_dump(mode="json", exclude_none=True) | {
                "findings": [f.finding_id for f in outcome.findings],
                "proposals": [p.proposal_id for p in outcome.proposals]}, 0
        case "experiment":
            try:
                run = Improver(store, SupervisorPolicy(), "experiment").evaluate(args.proposal_id)
            except (ExperimentError, LookupError) as error:
                return {"error": str(error) or "no such proposal"}, 1
            return {"experiment": json.loads(run.model_dump_json())}, 0
    raise AssertionError(args.command)  # pragma: no cover
