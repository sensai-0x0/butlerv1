"""`butler-intel hypothesis …`: investigate hypotheses. Agents may do all of this; only people approve or reject."""

from __future__ import annotations

import argparse
from collections.abc import Callable
from typing import Any

from .application import Workspace
from .application.investigate_hypothesis import add_evidence, investigate, record_result, refute, support
from .domain._common import iso
from .domain.candidate import KnowledgeCandidate

Emit = Callable[[object, bool], None]
DEFAULT_BY = "agent:cli"


def _row(c: KnowledgeCandidate) -> dict[str, Any]:
    return {"id": c.id, "key": c.key, "status": c.status.value, "verification_method": c.verification_method}


def register(sub: argparse._SubParsersAction, emit: Emit) -> None:  # type: ignore[type-arg]
    def run_investigate(ws: Workspace, args: argparse.Namespace) -> int:
        emit(_row(investigate(ws, args.id, args.by, args.method)), args.json)
        return 0

    def run_support(ws: Workspace, args: argparse.Namespace) -> int:
        emit(_row(support(ws, args.id, args.by, args.reason, tuple(args.evidence))), args.json)
        return 0

    def run_refute(ws: Workspace, args: argparse.Namespace) -> int:
        emit(_row(refute(ws, args.id, args.by, args.reason, tuple(args.evidence))), args.json)
        return 0

    def run_result(ws: Workspace, args: argparse.Namespace) -> int:
        record_result(ws, args.id, args.by, args.text)
        emit({"id": args.id, "recorded": "result"}, args.json)
        return 0

    def run_evidence(ws: Workspace, args: argparse.Namespace) -> int:
        added = add_evidence(ws, args.id, args.ref, against=args.against, by=args.by)
        emit({"id": args.id, "ref": args.ref, "against": args.against, "added": added}, args.json)
        return 0

    def run_notes(ws: Workspace, args: argparse.Namespace) -> int:
        rows = [
            {
                "kind": n.kind.value,
                "text": n.text,
                "by": n.recorded_by,
                "from": n.status_from.value if n.status_from else None,
                "to": n.status_to.value if n.status_to else None,
                "at": iso(n.recorded_at),
            }
            for n in ws.store.hypothesis_notes.for_hypothesis(args.id)
        ]
        emit(rows, args.json)
        return 0

    group = sub.add_parser("hypothesis", help="investigate a hypothesis (candidate); never approves")
    actions = group.add_subparsers(dest="action", required=True)

    def action(name: str, handler: Callable[[Workspace, argparse.Namespace], int], help_text: str):
        p = actions.add_parser(name, help=help_text)
        p.add_argument("id", help="candidate id, e.g. cand_…")
        p.add_argument("--by", default=DEFAULT_BY, help="who is investigating (agent:<name> or a person)")
        p.set_defaults(handler=handler)
        return p

    action("investigate", run_investigate, "start an investigation").add_argument("--method", required=True)
    for name, handler, text in (
        ("support", run_support, "evidence agrees"),
        ("refute", run_refute, "evidence disagrees"),
    ):
        p = action(name, handler, text)
        p.add_argument("--reason", required=True)
        p.add_argument("--evidence", action="append", default=[], help="record ref, e.g. exp_… (repeatable)")
    action("result", run_result, "record an experiment or evaluation result").add_argument("--text", required=True)
    p = action("evidence", run_evidence, "attach a record as evidence")
    p.add_argument("--ref", required=True)
    p.add_argument("--against", action="store_true")
    action("notes", run_notes, "show the hypothesis's history")
