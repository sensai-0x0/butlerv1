"""Path-scoped rules (knowledge-architecture.md, Phase 2): rules load only where they apply.

Every `.claude/rules/*.md` either has no frontmatter (always loaded) or a `paths:` list whose patterns
each match at least one real file. Every domain rule in `.agents/rules/` has a scoped companion that
points to it, so it loads automatically when an agent touches that domain.
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
CLAUDE_RULES = REPO / ".claude" / "rules"
AGENTS_RULES = REPO / ".agents" / "rules"
ALWAYS_LOADED = {"architecture.md", "collaboration.md", "memory-governance.md", "security.md", "testing-and-evals.md"}
FRONTMATTER_RE = re.compile(r"\A---\n(.*?)\n---\n", re.S)


def frontmatter_paths(path: Path) -> list[str] | None:
    """The `paths:` list, or None when the file has no frontmatter. Fails on anything malformed."""
    match = FRONTMATTER_RE.match(path.read_text(encoding="utf-8"))
    if match is None:
        return None
    lines = [line for line in match.group(1).splitlines() if line.strip()]
    assert lines and lines[0].strip() == "paths:", f"{path.name}: frontmatter must start with 'paths:'"
    items = []
    for line in lines[1:]:
        item = re.fullmatch(r'\s+-\s+"([^"]+)"', line)
        assert item, f"{path.name}: each path must be a quoted list item, got {line!r}"
        items.append(item.group(1))
    assert items, f"{path.name}: paths list is empty"
    return items


RULE_FILES = sorted(CLAUDE_RULES.glob("*.md"))


@pytest.mark.parametrize("rule", RULE_FILES, ids=lambda p: p.name)
def test_scoped_rule_paths_match_real_files(rule: Path) -> None:
    paths = frontmatter_paths(rule)
    if rule.name in ALWAYS_LOADED:
        assert paths is None, f"{rule.name} is a general rule and must stay always-loaded"
        return
    assert paths, f"{rule.name} is a domain rule and must be path-scoped"
    for pattern in paths:
        assert any(REPO.glob(pattern)), f"{rule.name}: pattern {pattern!r} matches no file"


def test_every_domain_rule_has_a_scoped_companion() -> None:
    scoped_text = "\n".join(p.read_text(encoding="utf-8") for p in RULE_FILES if p.name not in ALWAYS_LOADED)
    for domain_rule in sorted(AGENTS_RULES.glob("*.md")):
        ref = f".agents/rules/{domain_rule.name}"
        assert ref in scoped_text, f"no scoped rule in .claude/rules points to {ref}"


def test_scoped_rules_stay_small() -> None:
    for rule in RULE_FILES:
        if rule.name not in ALWAYS_LOADED:
            assert len(rule.read_text(encoding="utf-8").splitlines()) <= 30, f"{rule.name} is too long to be a pointer"
