"""`butler-intel` command-line interface for humans, skills and the flush worker.

Hooks do not use this CLI: they write the local session journal and read the knowledge
snapshot (stdlib only). Everything that touches Postgres — reviewing, approving, evaluating,
flushing journals, importing the legacy SQLite store — lives here.
"""

from __future__ import annotations

import argparse
import fcntl
import getpass
import json
import os
import sys
from collections.abc import Callable, Iterator, Sequence
from contextlib import contextmanager
from pathlib import Path

from .application import HookContext, StorageUnavailable, Workspace, open_workspace
from .application.approve_knowledge import approve, reject
from .application.capture_experience import capture, prune
from .application.evaluate_agent import evaluate_retrieval, session_health
from .application.flush_journal import export_snapshot, flush, memory_overview
from .application.import_legacy import import_sqlite
from .application.normative_sync import sync_normative
from .application.propose_knowledge import propose
from .application.reflect_session import reflect
from .application.retrieve_context import context_for, retrieve
from .application.supersede_knowledge import history, propose_supersession, retire
from .cli_hypotheses import register as register_hypotheses
from .cli_loops import register_local, register_phase
from .cli_tasks import register as register_tasks
from .config import load_config
from .domain.candidate import UNDECIDED, CandidateStatus, KnowledgeCandidate
from .domain.evidence import Evidence
from .domain.knowledge import KnowledgeKind
from .evaluation.datasets import DatasetError
from .governance import GovernanceError
from .ingestion import git_events, test_results
from .storage.codec import CodecError
from .storage.journal import SessionJournal

EXIT_OK, EXIT_ERROR, EXIT_GATE_FAILED = 0, 1, 2
CLI_SESSION = "cli"
FLUSH_LOCK_FILENAME = "flush.lock"
# Commands that change governed memory refresh the hook-readable snapshot when they succeed.
SNAPSHOT_AFTER = frozenset({"propose", "approve", "reject", "supersede", "retire", "import-sqlite", "consolidate"})


def _emit(data: object, as_json: bool) -> None:
    if as_json:
        print(json.dumps(data, indent=2, default=str))
    elif isinstance(data, list):
        for row in data:
            print(row if isinstance(row, str) else json.dumps(row, default=str))
    else:
        print(data if isinstance(data, str) else json.dumps(data, indent=2, default=str))


def _reviewer(args: argparse.Namespace) -> str:
    """The reviewer is the OS account running the command, never a name passed as data.

    Agents can run a decision only after the human accepts the PreToolUse permission prompt.
    """
    return getpass.getuser()


def _journal(ws: Workspace) -> SessionJournal:
    return SessionJournal(ws.config.journal_dir)


def cmd_init(ws: Workspace, args: argparse.Namespace) -> int:
    normative = sync_normative(ws, ws.config.project_root)
    _emit({**ws.store.describe(), "snapshot_items": export_snapshot(ws), "normative": normative}, args.json)
    return EXIT_OK


def cmd_memory(ws: Workspace, args: argparse.Namespace) -> int:
    _emit(memory_overview(ws, _journal(ws)), True)
    return EXIT_OK


@contextmanager
def _flush_lock(home: Path) -> Iterator[None]:
    """Workers run one at a time (session end and the next session start can overlap)."""
    home.mkdir(parents=True, exist_ok=True)
    fd = os.open(home / FLUSH_LOCK_FILENAME, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def cmd_flush(ws: Workspace, args: argparse.Namespace) -> int:
    with _flush_lock(ws.config.home):
        result = flush(ws, _journal(ws), session_id=args.session, checkpoint=args.checkpoint)
    _emit({name: getattr(result, name) for name in result.__slots__}, args.json)
    return EXIT_OK


def cmd_snapshot(ws: Workspace, args: argparse.Namespace) -> int:
    _emit({"snapshot": str(ws.config.snapshot_path), "items": export_snapshot(ws)}, args.json)
    return EXIT_OK


def cmd_import_sqlite(ws: Workspace, args: argparse.Namespace) -> int:
    source = Path(args.path).expanduser() if args.path else ws.config.legacy_sqlite_path
    _emit({"source": str(source), "imported": import_sqlite(ws, source)}, args.json)
    return EXIT_OK


def cmd_retrieve(ws: Workspace, args: argparse.Namespace) -> int:
    if args.context:
        _emit(context_for(ws, args.query, args.path, agent=args.agent) or "(no matching approved knowledge)", False)
        return EXIT_OK
    rows = [
        {
            "key": s.item.key,
            "v": s.item.version,
            "kind": s.item.kind.value,
            "title": s.item.title,
            "score": s.score,
            "agent": s.item.agent,
        }
        for s in retrieve(ws, args.query, args.path, args.limit, agent=args.agent)
    ]
    _emit(rows, args.json)
    return EXIT_OK


def cmd_propose(ws: Workspace, args: argparse.Namespace) -> int:
    candidate = KnowledgeCandidate(
        key=args.key,
        kind=KnowledgeKind(args.kind),
        title=args.title,
        body=args.body,
        proposed_by=args.proposed_by,
        source_session=args.session or CLI_SESSION,
        evidence=tuple(Evidence.from_token(t) for t in args.evidence),
        scope=tuple(args.scope),
        confidence=args.confidence,
        supersedes_key=args.key if args.supersedes else None,
        agent=args.agent,
    )
    saved = propose(ws, candidate)
    _emit({"candidate": saved.id, "status": saved.status.value}, args.json)
    return EXIT_OK


def cmd_candidates(ws: Workspace, args: argparse.Namespace) -> int:
    status = None if args.status == "all" else UNDECIDED if args.status == "undecided" else CandidateStatus(args.status)
    rows = [
        {
            "id": c.id,
            "key": c.key,
            "kind": c.kind.value,
            "title": c.title,
            "by": c.proposed_by,
            "status": c.status.value,
            "evidence": [e.to_token() for e in c.evidence],
            "supersedes": c.supersedes_key,
            **({"body": c.body} if args.verbose else {}),
        }
        for c in ws.candidates.list(status)
    ]
    _emit(rows, args.json)
    return EXIT_OK


def cmd_approve(ws: Workspace, args: argparse.Namespace) -> int:
    item = approve(ws, args.candidate_id, _reviewer(args), args.rationale)
    _emit({"knowledge": item.id, "key": item.key, "version": item.version}, args.json)
    return EXIT_OK


def cmd_reject(ws: Workspace, args: argparse.Namespace) -> int:
    decision = reject(ws, args.candidate_id, _reviewer(args), args.rationale)
    _emit({"decision": decision.id, "verdict": decision.verdict.value}, args.json)
    return EXIT_OK


def cmd_supersede(ws: Workspace, args: argparse.Namespace) -> int:
    saved = propose_supersession(
        ws,
        args.key,
        args.title,
        args.body,
        args.proposed_by,
        args.session or CLI_SESSION,
        tuple(Evidence.from_token(t) for t in args.evidence),
    )
    _emit({"candidate": saved.id, "supersedes": args.key}, args.json)
    return EXIT_OK


def cmd_retire(ws: Workspace, args: argparse.Namespace) -> int:
    item = retire(ws, args.key, _reviewer(args), args.rationale)
    _emit({"retired": item.id, "key": item.key, "version": item.version}, args.json)
    return EXIT_OK


def cmd_knowledge(ws: Workspace, args: argparse.Namespace) -> int:
    items = history(ws, args.key) if args.key else ws.knowledge.active()
    rows = [
        {
            "id": i.id,
            "key": i.key,
            "v": i.version,
            "kind": i.kind.value,
            "status": i.status.value,
            "title": i.title,
            "approved_by": i.provenance.approved_by,
            **({"body": i.body} if args.verbose else {}),
        }
        for i in items
    ]
    _emit(rows, args.json)
    return EXIT_OK


def cmd_reflect(ws: Workspace, args: argparse.Namespace) -> int:
    r = reflect(ws, args.session, propose_candidates=not args.no_propose)
    _emit(
        {
            "reflection": r.id,
            "events": r.experience_count,
            "failures": r.failure_count,
            "highlights": list(r.highlights),
            "candidates": list(r.candidate_ids),
        },
        args.json,
    )
    return EXIT_OK


def cmd_eval(ws: Workspace, args: argparse.Namespace) -> int:
    thresholds = {"recall_at_k": args.min_recall, "mrr": args.min_mrr}
    report, reasons = evaluate_retrieval(
        ws, Path(args.dataset), k=args.k, thresholds=thresholds, persist=not args.no_persist
    )
    _emit(
        {
            "dataset": report.dataset,
            "passed": report.passed,
            "metrics": dict(report.metrics),
            "reasons": reasons,
            "cases": [r.case_id for r in report.results if r.recall < 1.0],
        },
        args.json,
    )
    return EXIT_OK if report.passed else EXIT_GATE_FAILED


def cmd_health(ws: Workspace, args: argparse.Namespace) -> int:
    _emit(session_health(ws, args.session), args.json)
    return EXIT_OK


def cmd_ingest_tests(ws: Workspace, args: argparse.Namespace) -> int:
    summary = test_results.parse_junit(Path(args.junit).read_text(encoding="utf-8"), args.suite)
    exp = capture(ws, test_results.to_experience(summary, args.session or CLI_SESSION))
    _emit({"experience": exp.id, "status": summary.status, "failed": summary.failed}, args.json)
    return EXIT_OK


def cmd_ingest_git(ws: Workspace, args: argparse.Namespace) -> int:
    commits = git_events.recent_commits(ws.config.project_root, limit=args.limit)
    ids = [capture(ws, git_events.to_experience(c, args.session or CLI_SESSION)).id for c in commits]
    _emit({"captured": len(ids)}, args.json)
    return EXIT_OK


def cmd_prune(ws: Workspace, args: argparse.Namespace) -> int:
    _emit({"deleted": prune(ws, args.days)}, args.json)
    return EXIT_OK


def _add_review_args(p: argparse.ArgumentParser) -> None:
    p.add_argument("--rationale", required=True)


def _add_proposal_args(p: argparse.ArgumentParser) -> None:
    p.add_argument("--title", required=True)
    p.add_argument("--body", required=True)
    p.add_argument("--evidence", action="append", default=[], help="kind:ref, e.g. commit:abc123 (repeatable)")
    p.add_argument("--proposed-by", default="agent:cli")
    p.add_argument("--session")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="butler-intel", description=__doc__)
    parser.add_argument("--json", action="store_true", help="emit JSON")
    sub = parser.add_subparsers(dest="command", required=True)
    handlers: dict[str, Callable[[Workspace, argparse.Namespace], int]] = {}

    def add(name: str, handler: Callable[[Workspace, argparse.Namespace], int], help_text: str):
        handlers[name] = handler
        p = sub.add_parser(name, help=help_text)
        p.set_defaults(handler=handler)
        return p

    add("init", cmd_init, "migrate the PostgreSQL database and refresh the knowledge snapshot")
    add("memory", cmd_memory, "show every tier of the memory hierarchy with counts")
    p = add("flush", cmd_flush, "move session journals into Postgres, reflect, prune, refresh snapshot")
    p.add_argument("--session", help="flush only this session")
    p.add_argument("--checkpoint", action="store_true", help="reflect a live session without proposing")
    add("snapshot", cmd_snapshot, "re-export approved knowledge for hooks")
    p = add("import-sqlite", cmd_import_sqlite, "import a legacy SQLite store (idempotent)")
    p.add_argument("path", nargs="?", help="defaults to $BUTLER_INTEL_HOME/intelligence.sqlite3")
    p = add("retrieve", cmd_retrieve, "rank approved knowledge for a query")
    p.add_argument("query")
    p.add_argument("--path", default="")
    p.add_argument("--limit", type=int)
    p.add_argument("--context", action="store_true", help="print the exact context block hooks inject")
    p.add_argument("--agent", help="also include this specialist agent's memory (e.g. macos-engineer)")
    p = add("propose", cmd_propose, "propose a knowledge candidate for human review")
    p.add_argument("--key", required=True)
    p.add_argument("--kind", required=True, choices=[k.value for k in KnowledgeKind])
    p.add_argument("--scope", action="append", default=[], help="repo-relative path prefix (repeatable)")
    p.add_argument("--confidence", type=float, default=0.6)
    p.add_argument("--supersedes", action="store_true", help="replace the active version of --key")
    p.add_argument("--agent", help="memory only this specialist agent retrieves (not for rules or decisions)")
    _add_proposal_args(p)
    p = add("candidates", cmd_candidates, "list candidates")
    p.add_argument("--status", default="undecided", choices=[*[s.value for s in CandidateStatus], "undecided", "all"])
    p.add_argument("--verbose", action="store_true")
    for name, handler in (("approve", cmd_approve), ("reject", cmd_reject)):
        p = add(name, handler, f"{name} a candidate (human only)")
        p.add_argument("candidate_id")
        _add_review_args(p)
    p = add("supersede", cmd_supersede, "propose a new version of active knowledge")
    p.add_argument("key")
    _add_proposal_args(p)
    p = add("retire", cmd_retire, "retire active knowledge (human only)")
    p.add_argument("key")
    _add_review_args(p)
    p = add("knowledge", cmd_knowledge, "list active knowledge, or one key's history")
    p.add_argument("--key")
    p.add_argument("--verbose", action="store_true")
    p = add("reflect", cmd_reflect, "reflect on a session and propose candidates")
    p.add_argument("session")
    p.add_argument("--no-propose", action="store_true")
    p = add("eval", cmd_eval, "evaluate retrieval against a JSONL dataset")
    p.add_argument("dataset")
    p.add_argument("--k", type=int, default=5)
    p.add_argument("--min-recall", type=float, default=0.8)
    p.add_argument("--min-mrr", type=float, default=0.6)
    p.add_argument("--no-persist", action="store_true")
    p = add("health", cmd_health, "session or recent-activity health metrics")
    p.add_argument("--session")
    p = add("ingest-tests", cmd_ingest_tests, "record a JUnit XML result")
    p.add_argument("junit")
    p.add_argument("--suite", required=True)
    p.add_argument("--session")
    p = add("ingest-git", cmd_ingest_git, "record recent commit subjects and areas")
    p.add_argument("--limit", type=int, default=20)
    p.add_argument("--session")
    p = add("prune", cmd_prune, "delete experiences older than the retention window")
    p.add_argument("--days", type=int, default=30)
    register_phase(add, _emit)
    register_hypotheses(sub, _emit)
    register_tasks(sub)
    register_local(sub)
    return parser


def _database_error(exc: Exception) -> str:
    """The server's primary message only: never DETAIL (row values) or connection strings."""
    diag = getattr(exc, "diag", None)
    primary = getattr(diag, "message_primary", None)
    return f"database refused the operation: {primary}" if primary else f"database error ({type(exc).__name__})"


def _run(ws: Workspace, args: argparse.Namespace) -> int:
    code = args.handler(ws, args)
    if code == EXIT_OK and args.command in SNAPSHOT_AFTER:
        export_snapshot(ws)
    return code


def _run_local(args: argparse.Namespace) -> int:
    """Fast-loop commands: session journal only, never the database (and never imports psycopg)."""
    config = load_config()
    ctx = HookContext(config=config, experiences=SessionJournal(config.journal_dir))
    try:
        return args.local_handler(ctx, args, _emit)
    except ValueError as exc:  # DecisionError, UsageError and invalid input
        print(f"error: {exc}", file=sys.stderr)
        return EXIT_ERROR


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if getattr(args, "local_handler", None) is not None:
        return _run_local(args)

    import psycopg

    from .storage.postgres.connection import MigrationError

    config = load_config()
    try:
        with open_workspace(config) as ws:
            return _run(ws, args)
    except (GovernanceError, DatasetError, StorageUnavailable, MigrationError, CodecError) as exc:
        print(f"error: {exc}", file=sys.stderr)
    except psycopg.Error as exc:
        print(f"error: {_database_error(exc)}", file=sys.stderr)
    except (ValueError, FileNotFoundError) as exc:
        print(f"error: {exc}", file=sys.stderr)
    return EXIT_ERROR


if __name__ == "__main__":
    sys.exit(main())
