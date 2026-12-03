"""`sensai-osint admin …`: login, the gate every other command passes, and background collection management."""

from __future__ import annotations

import argparse
import getpass
import sys
from collections.abc import Callable
from typing import Any

import keyring

from sensai_osint.admin.auth import AdminAuth, AdminError
from sensai_osint.admin.background import Background
from sensai_osint.admin.suggest import suggestions
from sensai_osint.admin.trigger_eval import score
from sensai_osint.authn import SERVICE
from sensai_osint.engine import Engine

SESSION_ACCOUNT = "admin.session"
BACKGROUND_ACCOUNT = "admin.background"
Emit = Callable[[Any], None]


def add_parser(sub: argparse._SubParsersAction) -> None:
    admin = sub.add_parser("admin", help="admin access and background collection")
    actions = admin.add_subparsers(dest="admin_action", required=True)
    actions.add_parser("login")
    actions.add_parser("logout")
    actions.add_parser("whoami")
    watch = actions.add_parser("watch")
    watch.add_argument("op", choices=("add", "list", "mention"))
    watch.add_argument("target", nargs="?", help="case id (add) or watch id (mention)")
    watch.add_argument("entity", nargs="?", help="type:value (add)")
    watch.add_argument("--playbook", default="attack-surface")
    watch.add_argument("--refresh-days", type=int, default=7)
    actions.add_parser("due")
    cycle = actions.add_parser("cycle")
    cycle.add_argument("--watch", help="run this watch now (otherwise: every due watch)")
    background = actions.add_parser("background")
    background.add_argument("op", choices=("enable", "disable", "run"))
    suggest = actions.add_parser("suggest")
    suggest.add_argument("case")
    actions.add_parser("eval-triggers")


def evaluate_triggers(emit: Emit) -> int:
    result = score()
    emit(result.__dict__ | {"passed": result.passed})
    return 0 if result.passed else 1


def session_admin(engine: Engine) -> str:
    """The gate: a valid admin session (or, for `admin background run`, the background token)."""
    return AdminAuth(engine.store.db).check(keyring.get_password(SERVICE, SESSION_ACCOUNT))


def login(engine: Engine, emit: Emit, prompt: Callable[[str], str] | None = None,
          secret: Callable[[str], str] | None = None) -> int:
    prompt = prompt or input  # looked up at call time, so another prompt (or a test) can stand in
    secret = secret or getpass.getpass
    auth = AdminAuth(engine.store.db)
    email = prompt("Admin email: ")
    if auth.needs_enrolment(email):
        session = auth.enrol(email, secret("Choose a password (12+ characters): "), secret("Confirm the password: "))
        engine.store.audit(session.admin_id, "admin.enrolled", None, "first login; password set")
    else:
        session = auth.login(email, secret("Password: "))
        engine.store.audit(session.admin_id, "admin.login", None, "session issued")
    engine.store.commit()
    keyring.set_password(SERVICE, SESSION_ACCOUNT, session.token)
    emit({"ok": True, "admin": session.admin_id, "expires_at": session.expires_at})
    return 0


def run(args: argparse.Namespace, engine: Engine, emit: Emit) -> int:
    if args.admin_action == "login":
        return login(engine, emit)
    if args.admin_action == "background" and args.op == "run":
        AdminAuth(engine.store.db).check_background(keyring.get_password(SERVICE, BACKGROUND_ACCOUNT))
        emit({"cycles": Background(engine).run_due()})
        return 0
    admin_id = session_admin(engine)
    auth, background = AdminAuth(engine.store.db), Background(engine)
    match args.admin_action:
        case "logout":
            auth.logout(keyring.get_password(SERVICE, SESSION_ACCOUNT))
            keyring.delete_password(SERVICE, SESSION_ACCOUNT)
            emit({"ok": True})
        case "whoami":
            emit({"admin": admin_id})
        case "watch":
            emit(_watch(args, engine, background, admin_id))
        case "due":
            emit([{"watch": w, "reason": v.reason} for w, v in background.due()])
        case "cycle":
            if args.watch:
                emit(background.run_cycle(args.watch, "admin_request", triggered_by="admin").summary())
            else:
                emit({"cycles": background.run_due()})
        case "background":
            if args.op == "enable":
                keyring.set_password(SERVICE, BACKGROUND_ACCOUNT, auth.enable_background(admin_id))
            else:
                auth.disable_background(admin_id)
                if keyring.get_password(SERVICE, BACKGROUND_ACCOUNT):
                    keyring.delete_password(SERVICE, BACKGROUND_ACCOUNT)
            engine.store.audit(admin_id, f"background.{args.op}d", None, "background collection")
            engine.store.commit()
            emit({"ok": True, "background": args.op})
        case "suggest":
            emit([s.as_dict() for s in suggestions(engine.store, args.case)])
    return 0


def _watch(args: argparse.Namespace, engine: Engine, background: Background, admin_id: str) -> Any:
    from sensai_osint.cli import parse_entity  # local import: cli imports this module

    if args.op == "add":
        if not args.target or not args.entity:
            raise ValueError("watch add needs a case id and a type:value entity")
        watch_id = background.add_watch(args.target, parse_entity(args.entity), args.playbook, args.refresh_days,
                                        admin_id)
        return {"ok": True, "watch": watch_id}
    if args.op == "mention":
        background.note_mention(args.target)
        return {"ok": True}
    rows = engine.store.db.execute("SELECT watch_id, case_id, subject_kind, playbook, auto, refresh_days, mentions"
                                   " FROM watches ORDER BY added_at").fetchall()
    keys = ("watch_id", "case_id", "subject_kind", "playbook", "auto", "refresh_days", "mentions")
    return [dict(zip(keys, r, strict=True)) for r in rows]


def gate_error(error: AdminError) -> int:
    sys.stdout.write(f'{{"ok": false, "error": "admin: {error}"}}\n')
    return 3
