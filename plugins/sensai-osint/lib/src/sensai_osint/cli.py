"""`sensai-osint` CLI: the single entry point the skills, Claude Code and Butler use. Output is JSON.

    sensai-osint doctor
    sensai-osint case open <case.toml> | list | status <case> | close <case> | delete <case>
    sensai-osint skill <case> <osint-infrastructure|osint-organisation|osint-person|osint-pivot> [--max-steps N]
    sensai-osint playbook <case> <name>        sensai-osint playbooks
    sensai-osint step <case> <tool> <type:value>
    sensai-osint pauses <case>                  sensai-osint decide <pause> --allow|--deny --reason "…"
    sensai-osint quarantine <case>              sensai-osint hold <id> --keep|--discard --reason "…"
    sensai-osint graph <case>                   sensai-osint report <case> [--for-cloud] [--out FILE]
    sensai-osint tools [install <tool>]         sensai-osint keys set <account>
    sensai-osint admin login|logout|whoami|due|cycle|suggest <case>|eval-triggers
    sensai-osint admin watch add <case> <type:value> [--playbook P] [--refresh-days N] | list | mention <watch>
    sensai-osint admin background enable|disable|run

Everything except doctor, playbooks, `tools list`, `admin login` and `admin eval-triggers` requires an
admin session.
"""

from __future__ import annotations

import argparse
import json
import sys
import tomllib
from pathlib import Path
from typing import Any

from sensai_osint import report as report_module
from sensai_osint.adapters import default_registry
from sensai_osint.admin import cli as admin_cli
from sensai_osint.admin.auth import AdminError
from sensai_osint.authn import KeychainSecrets, TouchIdApprover
from sensai_osint.cases import CaseSpec
from sensai_osint.engine import Engine
from sensai_osint.models import EntityRef, EntityType
from sensai_osint.playbooks import load_all
from sensai_osint.sandbox import SandboxRunner
from sensai_osint.store.cluster import Cluster, filevault_on
from sensai_osint.store.crypto import Sealer
from sensai_osint.store.repo import Store, connect
from sensai_osint.tooling import install, inventory


def emit(payload: Any) -> None:
    sys.stdout.write(json.dumps(payload, indent=2, default=str) + "\n")


def build_engine(cluster: Cluster | None = None) -> Engine:
    cluster = cluster or Cluster()
    cluster.start()
    secrets = KeychainSecrets()
    seal, lookup = secrets.store_keys()
    store = Store(connect(cluster.conninfo()), Sealer(seal, lookup))
    return Engine(store, SandboxRunner(), TouchIdApprover(), secrets)


def parse_entity(text: str) -> EntityRef:
    kind, _, value = text.partition(":")
    return EntityRef(type=EntityType(kind), value=value)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="sensai-osint", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("doctor")
    case = sub.add_parser("case")
    case.add_argument("action", choices=("open", "list", "status", "close", "delete"))
    case.add_argument("target", nargs="?")
    skill = sub.add_parser("skill")
    skill.add_argument("case")
    skill.add_argument("skill")
    skill.add_argument("--max-steps", type=int, default=20)
    play = sub.add_parser("playbook")
    play.add_argument("case")
    play.add_argument("name")
    sub.add_parser("playbooks")
    step = sub.add_parser("step")
    step.add_argument("case")
    step.add_argument("tool")
    step.add_argument("entity", help="type:value, e.g. domain:example.com")
    for name in ("pauses", "quarantine", "graph"):
        sub.add_parser(name).add_argument("case")
    decide = sub.add_parser("decide")
    decide.add_argument("pause")
    choice = decide.add_mutually_exclusive_group(required=True)
    choice.add_argument("--allow", action="store_true")
    choice.add_argument("--deny", action="store_true")
    decide.add_argument("--reason", required=True)
    hold = sub.add_parser("hold")
    hold.add_argument("item")
    keep = hold.add_mutually_exclusive_group(required=True)
    keep.add_argument("--keep", action="store_true")
    keep.add_argument("--discard", action="store_true")
    hold.add_argument("--reason", required=True)
    rep = sub.add_parser("report")
    rep.add_argument("case")
    rep.add_argument("--for-cloud", action="store_true")
    rep.add_argument("--out", type=Path)
    tools = sub.add_parser("tools")
    tools.add_argument("action", nargs="?", choices=("list", "install"), default="list")
    tools.add_argument("tool", nargs="?")
    admin_cli.add_parser(sub)
    keys = sub.add_parser("keys")
    keys.add_argument("action", choices=("set",))
    keys.add_argument("account", choices=("shodan",))
    return parser


def main(argv: list[str] | None = None, engine_factory=build_engine) -> int:
    args = _parser().parse_args(argv)
    try:
        return _dispatch(args, engine_factory)
    except AdminError as error:
        return admin_cli.gate_error(error)
    except (KeyError, ValueError, PermissionError, FileNotFoundError, RuntimeError) as error:
        emit({"ok": False, "error": f"{type(error).__name__}: {error}"})
        return 2


def _dispatch(args: argparse.Namespace, engine_factory) -> int:
    if args.command == "tools" and args.action == "list":
        emit([status.__dict__ for status in inventory(default_registry())])
        return 0
    if args.command == "playbooks":
        emit({name: {"summary": b.summary, "subjects": b.subjects, "stages": [s.skill for s in b.stages]}
              for name, b in load_all().items()})
        return 0
    if args.command == "doctor":
        return _doctor(engine_factory)
    if args.command == "admin" and args.admin_action == "eval-triggers":
        return admin_cli.evaluate_triggers(emit)  # pure scoring: no database, no session
    engine: Engine = engine_factory()
    if args.command == "admin":
        return admin_cli.run(args, engine, emit)
    admin_cli.session_admin(engine)  # every other command needs a valid admin session
    if args.command == "keys":
        emit({"ok": KeychainSecrets().set_secret(args.account)})
        return 0
    store = engine.store
    match args.command:
        case "case":
            return _case(engine, args)
        case "skill":
            emit([o.as_dict() for o in engine.pivot(args.case, args.skill, args.max_steps)])
        case "playbook":
            book = load_all()[args.name]
            subject = store.case(args.case).spec.subject_kind
            if subject not in book.subjects:
                raise PermissionError(f"playbook {book.name} is for {', '.join(s.value for s in book.subjects)} cases")
            emit({stage.skill: [o.as_dict() for o in engine.pivot(args.case, stage.skill, stage.max_steps)]
                  for stage in book.stages})
        case "step":
            ref = parse_entity(args.entity)
            entity = store.find_entity(args.case, ref)
            if entity is None:
                key, _ = store.upsert_entity(args.case, ref, depth=1)
                store.commit()
                entity = store.entity(key)
            emit(engine.run_step(args.case, args.tool, entity).as_dict())
        case "pauses":
            emit(store.pauses(args.case))
        case "decide":
            engine.decide(args.pause, allow=args.allow, reason=args.reason)
            emit({"ok": True, "pause": args.pause, "allowed": args.allow})
        case "quarantine":
            emit(store.quarantined(args.case))
        case "hold":
            engine.resolve_quarantine(args.item, keep=args.keep, reason=args.reason)
            emit({"ok": True, "item": args.item, "kept": args.keep})
        case "graph":
            entities = {e.key: e for e in store.entities(args.case)}
            emit({"entities": [{"key": e.key, "type": e.ref.type.value, "value": e.ref.value, "depth": e.depth,
                                "subject": e.is_subject} for e in entities.values()],
                  "edges": [{"from": entities[s].ref.value, "to": entities[t].ref.value, "relation": r,
                             "confidence": c} for s, t, r, c in store.edges(args.case)]})
        case "report":
            text = report_module.build(store, args.case, for_cloud=args.for_cloud)
            if args.out:
                args.out.write_text(text, encoding="utf-8")
                args.out.chmod(0o600)
                emit({"ok": True, "report": str(args.out)})
            else:
                sys.stdout.write(text)
        case "tools":
            confirmed = install(args.tool, engine.registry, engine.approver)
            status = next(s for s in inventory(engine.registry) if s.name == args.tool)
            store.record_tool(args.tool, status.version, status.path, confirmed)
            store.commit()
            emit({"ok": True, **status.__dict__})
    return 0


def _case(engine: Engine, args: argparse.Namespace) -> int:
    store = engine.store
    match args.action:
        case "open":
            data = tomllib.loads(Path(args.target).read_text(encoding="utf-8"))
            case = engine.open_case(CaseSpec.model_validate(data))
            emit({"ok": True, "case_id": case.case_id, "authentication": case.authentication})
        case "list":
            emit(store.cases())
        case "status":
            case = store.case(args.target)
            emit({"case_id": case.case_id, "status": case.status.value, "subject": case.spec.subject_kind.value,
                  "entities": len(store.entities(args.target)), "steps": store.run_count(args.target),
                  "budget": case.spec.step_budget, "pending_decisions": len(store.pauses(args.target)),
                  "held_findings": len(store.quarantined(args.target)),
                  "next": [{"tool": t, "entity_type": e.ref.type.value}
                           for t, e in engine.candidates(args.target)[:10]]})
        case "close":
            store.close_case(args.target)
            store.commit()
            emit({"ok": True, "closed": args.target})
        case "delete":
            engine.delete_case(args.target)
            emit({"ok": True, "deleted": args.target})
    return 0


def _doctor(engine_factory) -> int:
    report: dict[str, Any] = {"filevault": filevault_on()}
    try:
        engine = engine_factory()
        ok, entries = engine.store.verify_audit()
        report |= {"database": "ok", "audit_chain_ok": ok, "audit_entries": entries}
    except Exception as error:
        report |= {"database": f"{type(error).__name__}: {error}"}
    report["tools"] = {s.name: s.installed for s in inventory(default_registry())}
    emit(report)
    return 0 if report.get("database") == "ok" and report.get("audit_chain_ok") else 1


if __name__ == "__main__":
    sys.exit(main())
