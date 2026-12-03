"""Protected evaluation datasets (S6): a committed SHA-256 manifest the verify gate checks.

The Supervisor judges itself and Butler against these files, so changing one is a reviewed human change: edit the
dataset, run `butler-supervisor-datasets --write`, and commit both. The gate runs `--check` and fails on any drift.
The Supervisor has no repository write path, so it can never move the goalposts it is measured by.
"""

from __future__ import annotations

import argparse
import hashlib
import sys
from importlib import resources
from importlib.resources.abc import Traversable
from pathlib import Path

MANIFEST = "manifest.sha256"
# Package datasets by file name; `evals/...` lives at the Supervisor package root (the memory-loop scenarios,
# ADR-0027), which exists in the repository the verify gate runs in.
PROTECTED = ("replay_v1.jsonl", "supervisor_reflection.jsonl", "evals/memory_loops.jsonl")
PACKAGE_ROOT = Path(__file__).resolve().parents[3]


def _root() -> Traversable:
    return resources.files("butler_supervisor.evaluation")


def expected() -> dict[str, str]:
    lines = _root().joinpath(MANIFEST).read_text(encoding="utf-8").splitlines()
    pairs = (line.split(maxsplit=1) for line in lines if line.strip() and not line.startswith("#"))
    return {name.strip(): digest for digest, name in pairs}


def _read(name: str) -> bytes | None:
    path = PACKAGE_ROOT / name if name.startswith("evals/") else None
    if path is not None:
        return path.read_bytes() if path.is_file() else None
    return _root().joinpath(name).read_bytes()


def actual() -> dict[str, str]:
    """Hashes of the protected datasets present; a missing one is reported by `problems()`."""
    return {name: hashlib.sha256(raw).hexdigest() for name in PROTECTED if (raw := _read(name)) is not None}


def problems() -> list[str]:
    want, have = expected(), actual()
    out = [f"{name}: missing" for name in PROTECTED if name not in have]
    out += [f"{name}: not in the manifest" for name in have if name not in want]
    out += [f"{name}: listed but not protected" for name in want if name not in have]
    out += [f"{name}: changed without updating the manifest" for name in have
            if name in want and want[name] != have[name]]
    return out


def render() -> str:
    header = ("# SHA-256 of the Supervisor's protected evaluation datasets. "
              "Update only with a reviewed dataset change.\n")
    return header + "".join(f"{digest}  {name}\n" for name, digest in sorted(actual().items()))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="butler-supervisor-datasets")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--check", action="store_true", help="fail if a protected dataset drifted")
    group.add_argument("--write", action="store_true", help="rewrite the manifest (a reviewed human change)")
    args = parser.parse_args(argv)
    if args.write:
        path = _root().joinpath(MANIFEST)
        with open(str(path), "w", encoding="utf-8") as handle:
            handle.write(render())
        sys.stdout.write(f"wrote {MANIFEST} for {len(PROTECTED)} datasets\n")
        return 0
    issues = problems()
    for issue in issues:
        sys.stderr.write(f"protected dataset: {issue}\n")
    return 1 if issues else 0
