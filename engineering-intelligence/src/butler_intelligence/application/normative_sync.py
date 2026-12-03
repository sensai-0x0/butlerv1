"""Use case: mirror the ADRs and rule files into the normative register (`butler-intel normative sync`).

Run by hand or by `init`, not by the background flush: several worktrees on different branches share
one database, and an automatic sync would flip the register between them. Files are read, never written.
"""

from __future__ import annotations

from collections import Counter
from pathlib import Path

from ..domain.link import LinkRelation
from ..domain.normative import NormKind, NormSource, parse_adr, parse_rule
from . import Workspace
from .memory_links import link

ADR_DIR = Path("docs/engineering-intelligence/adr")
RULE_DIRS = (Path(".claude/rules"), Path(".agents/rules"))
NOT_ADRS = frozenset({"README.md", "template.md"})


def discover(root: Path) -> tuple[list[NormSource], list[str]]:
    """Parse every ADR and rule file under `root`. Returns (sources, warnings)."""
    sources: list[NormSource] = []
    warnings: list[str] = []
    for path in sorted((root / ADR_DIR).glob("*.md")):
        if path.name in NOT_ADRS:
            continue
        try:
            sources.append(parse_adr(path.relative_to(root).as_posix(), path.read_text(encoding="utf-8")))
        except ValueError as exc:
            warnings.append(str(exc))
    for directory in RULE_DIRS:
        for path in sorted((root / directory).glob("*.md")):
            sources.append(parse_rule(path.relative_to(root).as_posix(), path.read_text(encoding="utf-8")))
    numbers = Counter(s.number for s in sources if s.kind is NormKind.ADR)
    warnings.extend(f"ADR-{n:04d} is used by {count} files" for n, count in sorted(numbers.items()) if count > 1)
    return sources, warnings


def sync_normative(ws: Workspace, root: Path) -> dict[str, object]:
    sources, warnings = discover(root)
    by_number: dict[int, list[str]] = {}
    for s in sources:
        if s.number is not None:
            by_number.setdefault(s.number, []).append(s.id)
    with ws.store.transaction():
        counts = ws.store.normative.apply(sources, ws.clock())
        for s in sources:
            for number in s.supersedes_numbers:
                targets = by_number.get(number, [])
                if len(targets) == 1:  # an ambiguous number is reported, never guessed
                    link(ws, s.id, targets[0], LinkRelation.SUPERSEDES)
    return {**counts, "warnings": warnings}
