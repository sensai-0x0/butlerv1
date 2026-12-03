"""`butler-supervisor` developer CLI (tasks P1.6, P8.2 subset). There is no approve or promote command.

The store key never appears in argv, env or files: it is read from the developer Keychain (service
`com.metacogna.butler.dev`, account `butler.supervisor.store.key`, base64) or, for scripts and tests, from stdin.
"""

from __future__ import annotations

import argparse
import base64
import json
import logging
import subprocess
import sys
from pathlib import Path

from butler_supervisor import cli_views
from butler_supervisor.maintenance.check import check_memory
from butler_supervisor.maintenance.maintain import loop_overview, maintain
from butler_supervisor.ops import backup, doctor, restore
from butler_supervisor.processlog.export import export_ocel
from butler_supervisor.storage import migrator
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import system_clock
from butler_supervisor.storage.database import StoreError, open_existing_store, open_store
from butler_supervisor.storage.events import EventStore

# Two stores: the developer's own, and the one Butler.app runs (inspected read-only; its Keychain item is the
# one SupervisorController creates, so macOS asks the person before the CLI may read it).
STORES = {
    "dev": (Path.home() / "Library" / "Application Support" / "Butler" / "dev" / "Supervisor",
            "com.metacogna.butler.dev", "butler.supervisor.store.key"),
    "app": (Path.home() / "Library" / "Application Support" / "Butler" / "Supervisor",
            "com.metacogna.butler", "butler.supervisor.store"),
}
# backup rotates files in Butler's directory; reflect and experiment write records
WRITE_COMMANDS = frozenset({"ingest", "restore", "backup", "maintain", "reflect", "experiment"})


def read_key(source: str, store: str = "dev") -> bytes:
    if source == "stdin":
        encoded = sys.stdin.readline().strip()
    else:
        _, service, account = STORES[store]
        proc = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", service,
                               "-a", account, "-w"], capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise StoreError(f"no store key in the Keychain ({service} / {account})")
        encoded = proc.stdout.strip()
    key = base64.b64decode(encoded, validate=True)
    if len(key) != 32:
        raise StoreError("store key must decode to 32 bytes")
    return key


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="butler-supervisor", description=__doc__)
    parser.add_argument("--store", choices=tuple(STORES), default="dev",
                        help="dev: your developer store; app: Butler.app's store, read-only")
    parser.add_argument("--dir", type=Path, help="store directory (default: the chosen store's)")
    parser.add_argument("--workspace", default="ws-local")
    parser.add_argument("--key-from", choices=("keychain", "stdin"), default="keychain")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("status", help="migration revision and row counts")
    sub.add_parser("doctor", help="integrity, migrations, audit chain, permissions, restore drill")
    sub.add_parser("audit-verify", help="verify the audit hash chain")
    sub.add_parser("backup", help="write a sealed backup (keeps 7)")
    restore_cmd = sub.add_parser("restore", help="verify and restore a sealed backup")
    restore_cmd.add_argument("backup", type=Path)
    ingest = sub.add_parser("ingest", help="ingest a JSON array of SupervisorEvents from a file (development)")
    ingest.add_argument("file", type=Path)
    export = sub.add_parser("export-ocel", help="write the process log as an OCEL 2.0 SQLite file")
    export.add_argument("destination", type=Path)
    maintain_cmd = sub.add_parser("maintain", help="prune: governed retention, then the memory loops that are due")
    maintain_cmd.add_argument("--milestone", action="store_true", help="a milestone was reached: run the phase loop")
    sub.add_parser("loops", help="recent memory-loop runs and when each loop is next due")
    sub.add_parser("check", help="memory integrity: lifecycle moves, approvals, links, loop health")
    cli_views.add_commands(sub)
    return parser


def serve(argv: list[str] | None = None) -> int:
    """`butler-supervisor-serve`: the stdio process Butler.app launches. Keys arrive in supervisor.hello."""
    parser = argparse.ArgumentParser(prog="butler-supervisor-serve")
    parser.add_argument("--dir", type=Path, default=Path.home() / "Library" / "Application Support" / "Butler"
                        / "Supervisor")
    parser.add_argument("--policy", type=Path, help="policy.json whose hash must match the one Butler pinned")
    args = parser.parse_args(argv)
    import os

    from butler_supervisor import diagnostics
    from butler_supervisor.api.server import SupervisorServer

    os.umask(0o077)
    diagnostics.configure()
    diagnostics.log("serve_start")
    code = 1
    try:
        code = SupervisorServer(args.dir, args.policy).serve(sys.stdin.buffer, sys.stdout.buffer)
        return code
    except Exception as error:
        diagnostics.log("serve_crash", level=logging.ERROR, error_class=type(error).__name__)
        raise
    finally:
        diagnostics.log("serve_exit", code=str(code))


def _emit(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, indent=2, sort_keys=True) + "\n")


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    if args.command == "review":  # the repository, not a store: no key needed, never fails a push
        _emit(cli_views.run_review(args))
        return 0
    args.dir = args.dir or STORES[args.store][0]
    try:
        if args.store == "app" and args.command in WRITE_COMMANDS:
            raise StoreError(f"Butler.app's store is read-only from the CLI; {args.command} is refused")
        key = read_key(args.key_from, args.store)
        if args.command == "restore":
            restore(args.backup, args.dir, key, args.workspace)
            _emit({"restored": str(args.backup)})
            return 0
        store = open_existing_store(args.dir, key) if args.store == "app" else open_store(args.dir, key, args.workspace)
    except StoreError as error:
        sys.stderr.write(f"error: {error}\n")
        return 2
    try:
        return _run(args, store, key)
    finally:
        store.close()


def _run(args: argparse.Namespace, store, key: bytes) -> int:
    if args.command in cli_views.STORE_COMMANDS:
        payload, code = cli_views.run_store_command(args, store)
        _emit(payload)
        return code
    match args.command:
        case "status":
            _emit({"revision": migrator.current(store.engine), **EventStore(store).counts()})
        case "doctor":
            report = doctor(store, key)
            _emit({"ok": report.ok, "checks": report.checks, "details": report.details})
            return 0 if report.ok else 1
        case "audit-verify":
            chain = AuditLog(store).verify()
            _emit({"ok": chain.ok, "entries": chain.entries, "first_bad_sequence": chain.first_bad_sequence})
            return 0 if chain.ok else 1
        case "backup":
            _emit({"backup": str(backup(store))})
        case "ingest":
            result = EventStore(store).ingest(json.loads(args.file.read_text(encoding="utf-8")))
            _emit(result.__dict__)
        case "export-ocel":
            _emit({"tables": export_ocel(store.engine, args.destination)})
        case "maintain":
            _emit(maintain(store, milestone=args.milestone).summary())
        case "loops":
            _emit(loop_overview(store))
        case "check":
            issues = check_memory(store, system_clock())
            ok = not any(i.severity == "error" for i in issues)
            _emit({"ok": ok, "issues": [i.__dict__ for i in issues]})
            return 0 if ok else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
