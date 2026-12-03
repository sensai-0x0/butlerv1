"""`butler-supervisor` developer CLI (tasks P1.6, P8.2 subset). There is no approve or promote command.

The store key never appears in argv, env or files: it is read from the developer Keychain (service
`com.metacogna.butler.dev`, account `butler.supervisor.store.key`, base64) or, for scripts and tests, from stdin.
"""

from __future__ import annotations

import argparse
import base64
import json
import subprocess
import sys
from pathlib import Path

from butler_supervisor.ops import backup, doctor, restore
from butler_supervisor.processlog.export import export_ocel
from butler_supervisor.storage import migrator
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.database import StoreError, open_store
from butler_supervisor.storage.events import EventStore

DEFAULT_DIR = Path.home() / "Library" / "Application Support" / "Butler" / "dev" / "Supervisor"
KEYCHAIN_SERVICE = "com.metacogna.butler.dev"
KEYCHAIN_ACCOUNT = "butler.supervisor.store.key"


def read_key(source: str) -> bytes:
    if source == "stdin":
        encoded = sys.stdin.readline().strip()
    else:
        proc = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", KEYCHAIN_SERVICE,
                               "-a", KEYCHAIN_ACCOUNT, "-w"], capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise StoreError(f"no store key in the Keychain ({KEYCHAIN_SERVICE} / {KEYCHAIN_ACCOUNT})")
        encoded = proc.stdout.strip()
    key = base64.b64decode(encoded, validate=True)
    if len(key) != 32:
        raise StoreError("store key must decode to 32 bytes")
    return key


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="butler-supervisor", description=__doc__)
    parser.add_argument("--dir", type=Path, default=DEFAULT_DIR, help="store directory")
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
    return parser


def serve(argv: list[str] | None = None) -> int:
    """`butler-supervisor-serve`: the stdio process Butler.app launches. Keys arrive in supervisor.hello."""
    parser = argparse.ArgumentParser(prog="butler-supervisor-serve")
    parser.add_argument("--dir", type=Path, default=Path.home() / "Library" / "Application Support" / "Butler"
                        / "Supervisor")
    parser.add_argument("--policy", type=Path, help="policy.json whose hash must match the one Butler pinned")
    args = parser.parse_args(argv)
    import os

    from butler_supervisor.api.server import SupervisorServer

    os.umask(0o077)
    return SupervisorServer(args.dir, args.policy).serve(sys.stdin.buffer, sys.stdout.buffer)


def _emit(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, indent=2, sort_keys=True) + "\n")


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        key = read_key(args.key_from)
        if args.command == "restore":
            restore(args.backup, args.dir, key, args.workspace)
            _emit({"restored": str(args.backup)})
            return 0
        store = open_store(args.dir, key, args.workspace)
    except StoreError as error:
        sys.stderr.write(f"error: {error}\n")
        return 2
    try:
        return _run(args, store, key)
    finally:
        store.close()


def _run(args: argparse.Namespace, store, key: bytes) -> int:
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
    return 0


if __name__ == "__main__":
    sys.exit(main())
