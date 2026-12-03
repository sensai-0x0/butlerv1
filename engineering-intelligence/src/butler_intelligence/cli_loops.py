"""CLI commands for the fast loop (decide, decisions) and the phase loop (consolidate, phase-reviews).

`decide` and `decisions` are local: they write and read the session journal only, so they work
without a database (`LOCAL_COMMANDS`). The phase commands need Postgres like the rest of the CLI.
"""

from __future__ import annotations

import argparse
import getpass
from collections.abc import Callable
from datetime import datetime
from pathlib import Path
from typing import Any

from .application import HookContext, Workspace
from .application.check_integrity import Finding, db_findings, file_findings
from .application.consolidate_phase import consolidate
from .application.evaluate_memory import evaluate_memory
from .application.export_ocel import export_ocel
from .application.normative_sync import sync_normative
from .application.record_decision import (
    acknowledge,
    current_session,
    decide,
    reverse,
    session_decisions,
)
from .domain._common import iso, parse_iso
from .domain.decision import Decision
from .domain.phase_review import PhaseReview
from .storage.codec import insight_to_json

LOCAL_COMMANDS = frozenset({"decide", "decisions"})
Emit = Callable[[object, bool], None]
Add = Callable[[str, Callable[[Workspace, argparse.Namespace], int], str], argparse.ArgumentParser]


class UsageError(ValueError):
    """The command line asked for something impossible; reported as a normal CLI error."""


def _decision_row(d: Decision) -> dict[str, Any]:
    return {
        "id": d.id,
        "session": d.session_id,
        "decision": d.text,
        "reason": d.reason,
        "alternatives": list(d.alternatives),
        "durable": d.durable,
        "status": d.status.value,
        **({"reversal_reason": d.reversal_reason} if d.reversal_reason else {}),
    }


def _review_row(r: PhaseReview, verbose: bool) -> dict[str, Any]:
    row: dict[str, Any] = {
        "id": r.id,
        "phase": r.phase,
        "window": [iso(r.window_start), iso(r.window_end)],
        "by": r.created_by,
        "metrics": dict(r.metrics),
        "insights": [i.title for i in r.insights],
        "candidates": list(r.candidate_ids),
    }
    if verbose:
        row["insights"] = [insight_to_json(i) for i in r.insights]
    return row


def cmd_decide(ctx: HookContext, args: argparse.Namespace, emit: Emit) -> int:
    session = args.session or current_session(ctx.config)
    if args.ack:
        decision = acknowledge(ctx, session, args.ack)
    elif args.reverse:
        decision = reverse(ctx, session, args.reverse, args.reason or "")
    elif args.text:
        decision = decide(ctx, session, args.text, args.reason or "", tuple(args.alt), args.durable)
    else:
        raise UsageError("give the decision text, or --ack <id>, or --reverse <id> --reason '...'")
    emit(_decision_row(decision), args.json)
    return 0


def cmd_decisions(ctx: HookContext, args: argparse.Namespace, emit: Emit) -> int:
    session = args.session or current_session(ctx.config)
    emit([_decision_row(d) for d in session_decisions(ctx.experiences, session)], args.json)
    return 0


CHECK_FAILED = 2


def _report(findings: list[Finding], emit: Emit, as_json: bool) -> int:
    emit([{"severity": f.severity, "code": f.code, "message": f.message, "ref": f.ref} for f in findings], as_json)
    return CHECK_FAILED if any(f.severity == "error" for f in findings) else 0


def cmd_check_files(ctx: HookContext, args: argparse.Namespace, emit: Emit) -> int:
    return _report(file_findings(ctx.config.project_root), emit, args.json)


def register_local(sub: argparse._SubParsersAction) -> None:  # type: ignore[type-arg]
    p = sub.add_parser("check-files", help="memory integrity checks on ADR/rule files (no database needed)")
    p.set_defaults(local_handler=cmd_check_files)
    p = sub.add_parser("decide", help="fast loop: record, --ack or --reverse a decision (no database needed)")
    p.add_argument("text", nargs="?", help="the decision, <= 140 chars")
    p.add_argument("--reason", help="why (required with --reverse)")
    p.add_argument("--alt", action="append", default=[], help="an alternative you rejected (repeatable, max 3)")
    p.add_argument("--durable", action="store_true", help="worth keeping beyond this session if it holds")
    p.add_argument("--ack", metavar="ID", help="acknowledge an earlier decision")
    p.add_argument("--reverse", metavar="ID", help="reverse an earlier decision (needs --reason)")
    p.add_argument("--session", help="defaults to the live Claude Code session")
    p.set_defaults(local_handler=cmd_decide)
    p = sub.add_parser("decisions", help="fast loop: list this session's decisions")
    p.add_argument("--session", help="defaults to the live Claude Code session")
    p.set_defaults(local_handler=cmd_decisions)


def register_phase(add: Add, emit: Emit) -> None:
    def cmd_consolidate(ws: Workspace, args: argparse.Namespace) -> int:
        since: datetime | None = parse_iso(args.since) if args.since else None
        review = consolidate(ws, args.phase, args.by or getpass.getuser(), since=since)
        emit(_review_row(review, args.verbose), args.json)
        return 0

    def cmd_phase_reviews(ws: Workspace, args: argparse.Namespace) -> int:
        emit([_review_row(r, args.verbose) for r in ws.store.phase_reviews.list(args.phase)], args.json)
        return 0

    p = add("consolidate", cmd_consolidate, "phase loop: consolidate insights when a milestone completes")
    p.add_argument("--phase", required=True, help="milestone or phase id, e.g. M3")
    p.add_argument("--since", help="ISO-8601 window start (default: end of the previous review)")
    p.add_argument("--by", help="who ran it (defaults to the OS user)")
    p.add_argument("--verbose", action="store_true")
    p = add("phase-reviews", cmd_phase_reviews, "list phase reviews")
    p.add_argument("--phase")
    p.add_argument("--verbose", action="store_true")

    def cmd_export_ocel(ws: Workspace, args: argparse.Namespace) -> int:
        since: datetime | None = parse_iso(args.since) if args.since else None
        destination = Path(args.path).expanduser()
        emit({"path": str(destination), "counts": export_ocel(ws, destination, since=since)}, args.json)
        return 0

    def cmd_normative(ws: Workspace, args: argparse.Namespace) -> int:
        if args.action == "sync":
            emit(sync_normative(ws, ws.config.project_root), args.json)
        else:
            rows = [
                {"id": n.id, "kind": n.kind.value, "number": n.number, "title": n.title, "status": n.status.value}
                for n in ws.store.normative.list()
            ]
            emit(rows, args.json)
        return 0

    def cmd_check(ws: Workspace, args: argparse.Namespace) -> int:
        root = ws.config.project_root
        return _report(file_findings(root) + db_findings(ws, root), emit, args.json)

    add("check", cmd_check, "memory integrity checks: files and the store (exit 2 on any error)")

    def cmd_eval_memory(ws: Workspace, args: argparse.Namespace) -> int:
        report, reasons = evaluate_memory(ws, Path(args.dataset), persist=not args.no_persist)
        failed = [r.case_id for r in report.results if r.reciprocal_rank < 1.0]
        problems = {r.case_id: list(r.retrieved_keys) for r in report.results if r.retrieved_keys}
        row = {"dataset": report.dataset, "passed": report.passed, "metrics": dict(report.metrics)}
        emit({**row, "reasons": reasons, "failed_cases": failed, "problems": problems}, args.json)
        return 0 if report.passed else CHECK_FAILED

    p = add("eval-memory", cmd_eval_memory, "memory eval: conflicts, staleness, provenance, regressions (exit 2)")
    p.add_argument("dataset", help="JSONL memory eval cases, e.g. engineering-intelligence/evals/memory.jsonl")
    p.add_argument("--no-persist", action="store_true")

    p = add("normative", cmd_normative, "normative register: mirror ADRs and rules (sync) or list them")
    p.add_argument("action", choices=["sync", "list"])

    p = add("export-ocel", cmd_export_ocel, "write episodes as an OCEL 2.0 SQLite file for process mining")
    p.add_argument("path", help="destination file, e.g. engineering.ocel.sqlite (replaced if it exists)")
    p.add_argument("--since", help="ISO-8601 start (default: everything retained)")
