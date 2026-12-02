#!/usr/bin/env python3
"""
Architecture Decision Record lifecycle for Butler: create, list, and transition ADRs
under docs/engineering-intelligence/adr/. Agents create `Proposed` ADRs; only a human moves one to `Accepted`.

Usage:
  python3 adr.py new --title "..." --context "..." --decision "..." --consequences "..." [--supersedes 3]
  python3 adr.py list [--json]
  python3 adr.py status 4 accepted --by "<human name>"
"""

import argparse
import json
import re
import sys
from datetime import date
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[4]
ADR_DIR = REPO_ROOT / "docs" / "engineering-intelligence" / "adr"
STATUSES = ("proposed", "accepted", "rejected", "deprecated", "superseded")
HUMAN_ONLY = {"accepted", "rejected", "deprecated"}
AGENT_PREFIXES = ("agent:", "subagent:", "claude", "hook:")
NAME_RE = re.compile(r"^(\d{4})-[a-z0-9-]+\.md$")
STATUS_RE = re.compile(r"^- \*\*Status:\*\* (.+)$", re.MULTILINE)
TITLE_RE = re.compile(r"^# ADR-\d{4}: (.+)$", re.MULTILINE)


def slugify(title: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")[:60] or "decision"


def display(path: Path) -> str:
    try:
        return str(path.relative_to(REPO_ROOT))
    except ValueError:
        return str(path)


def adr_files(adr_dir: Path) -> list[Path]:
    if not adr_dir.is_dir():
        return []
    return sorted(p for p in adr_dir.iterdir() if NAME_RE.match(p.name))


def find(adr_dir: Path, number: int) -> Path:
    for path in adr_files(adr_dir):
        if int(NAME_RE.match(path.name).group(1)) == number:
            return path
    raise SystemExit(f"error: ADR-{number:04d} not found in {adr_dir}")


def render(number: int, args: argparse.Namespace) -> str:
    supersedes = f"\n- **Supersedes:** ADR-{args.supersedes:04d}" if args.supersedes else ""
    return (
        f"# ADR-{number:04d}: {args.title.strip()}\n\n"
        f"- **Status:** Proposed\n- **Date:** {date.today().isoformat()}\n"
        f"- **Deciders:** _pending human review_{supersedes}\n\n"
        f"## Context\n\n{args.context.strip()}\n\n"
        f"## Decision\n\n{args.decision.strip()}\n\n"
        f"## Consequences\n\n{args.consequences.strip()}\n\n"
        "## Alternatives considered\n\n"
        f"{(args.alternatives or '_None recorded._').strip()}\n"
    )


def cmd_new(args: argparse.Namespace, adr_dir: Path) -> dict:
    for field in ("title", "context", "decision", "consequences"):
        if len(getattr(args, field).strip()) < 3:
            raise SystemExit(f"error: --{field} is required")
    if args.supersedes:
        find(adr_dir, args.supersedes)
    existing = adr_files(adr_dir)
    number = int(NAME_RE.match(existing[-1].name).group(1)) + 1 if existing else 1
    adr_dir.mkdir(parents=True, exist_ok=True)
    path = adr_dir / f"{number:04d}-{slugify(args.title)}.md"
    path.write_text(render(number, args), encoding="utf-8")
    return {"ok": True, "adr": f"ADR-{number:04d}", "path": display(path)}


def cmd_list(_args: argparse.Namespace, adr_dir: Path) -> dict:
    rows = []
    for path in adr_files(adr_dir):
        text = path.read_text(encoding="utf-8")
        status = STATUS_RE.search(text)
        title = TITLE_RE.search(text)
        rows.append(
            {
                "adr": f"ADR-{NAME_RE.match(path.name).group(1)}",
                "title": title.group(1) if title else path.stem,
                "status": status.group(1) if status else "unknown",
                "path": display(path),
            }
        )
    return {"ok": True, "adrs": rows}


def set_status(path: Path, status: str, extra: str = "") -> None:
    text = path.read_text(encoding="utf-8")
    label = status.capitalize() + extra
    path.write_text(STATUS_RE.sub(f"- **Status:** {label}", text, count=1), encoding="utf-8")


def cmd_status(args: argparse.Namespace, adr_dir: Path) -> dict:
    if args.status in HUMAN_ONLY and (not args.by.strip() or args.by.strip().lower().startswith(AGENT_PREFIXES)):
        raise SystemExit(f"error: moving an ADR to '{args.status}' requires --by <human name>")
    path = find(adr_dir, args.number)
    set_status(path, args.status, f" ({args.by.strip()}, {date.today().isoformat()})" if args.by else "")
    if args.status == "accepted":
        match = re.search(r"\*\*Supersedes:\*\* ADR-(\d{4})", path.read_text(encoding="utf-8"))
        if match:
            set_status(find(adr_dir, int(match.group(1))), "superseded", f" by ADR-{args.number:04d}")
    return {"ok": True, "adr": f"ADR-{args.number:04d}", "status": args.status}


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Butler ADR lifecycle")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--adr-dir", default=str(ADR_DIR), help=argparse.SUPPRESS)
    sub = parser.add_subparsers(dest="command", required=True)
    new = sub.add_parser("new")
    for field in ("title", "context", "decision", "consequences"):
        new.add_argument(f"--{field}", required=True)
    new.add_argument("--alternatives", default="")
    new.add_argument("--supersedes", type=int)
    sub.add_parser("list")
    status = sub.add_parser("status")
    status.add_argument("number", type=int)
    status.add_argument("status", choices=STATUSES)
    status.add_argument("--by", default="")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    handlers = {"new": cmd_new, "list": cmd_list, "status": cmd_status}
    result = handlers[args.command](args, Path(args.adr_dir))
    if args.json:
        print(json.dumps(result, indent=2))
    elif args.command == "list":
        for row in result["adrs"]:
            print(f"{row['adr']}  [{row['status']}]  {row['title']}")
    else:
        print(" ".join(f"{k}={v}" for k, v in result.items() if k != "ok"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
