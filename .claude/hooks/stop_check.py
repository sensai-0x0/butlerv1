#!/usr/bin/env python3
"""Stop: remind (or, if opted in, require) verification after edits to guarded areas.

Default is advisory: a `systemMessage` naming the areas edited since the last test run.
Set BUTLER_STOP_ENFORCE=1 to block the stop once until a test run is recorded.
Never blocks twice in a row (`stop_hook_active`) so it cannot loop.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

from common import REPO_ROOT, Payload, emit, hook_context, run

ENV_ENFORCE = "BUTLER_STOP_ENFORCE"
WRITE_TOOLS = frozenset({"Write", "Edit", "MultiEdit"})
MILESTONES_PATH = "plans/MILESTONES.md"
CONSOLIDATE_HINT = (
    "Butler: plans/MILESTONES.md changed. If a milestone is complete, run the phase loop: "
    "`uv run --project engineering-intelligence butler-intel consolidate --phase <milestone>` "
    "(see the butler-phase-review skill)."
)
VERIFY_HINTS: dict[str, str] = {
    "core/chrome/": "cd core/chrome/workflow-mirror && bun run lint && bun run typecheck && bun run test",
    "core/macos/": "python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests",
    "shared/schemas/": "python3 .agents/skills/butler-contracts/scripts/check_contracts.py",
    ".agents/": "python3 .agents/skills/butler-verify-gate/scripts/run_gate.py",
    "engineering-intelligence/": "cd engineering-intelligence && uv run --group dev pytest --cov",
}


def unverified_areas(experiences: list) -> list[str]:
    """Guarded areas with a successful edit after the most recent test run in this session."""
    areas: dict[str, None] = {}
    for exp in experiences:
        if exp.kind.value == "test_result" or exp.attr("is_test") == "true":
            areas.clear()
            continue
        path = exp.attr("path")
        if exp.kind.value != "tool_use" or exp.attr("tool") not in {"Write", "Edit", "MultiEdit"} or not path:
            continue
        for prefix in VERIFY_HINTS:
            if path.startswith(prefix):
                areas.setdefault(prefix, None)
    return list(areas)


MEMORY_DOC_PREFIXES = ("docs/engineering-intelligence/adr/", ".claude/rules/", ".agents/rules/", ".agents/memory/")
MAX_INTEGRITY_LINES = 3


def integrity_reminder(experiences: list, root: Path | str) -> str:
    """After edits to ADRs, rules or memory docs, run the file integrity checks (stdlib, offline)."""
    touched = any(
        exp.kind.value == "tool_use" and exp.attr("path").startswith(MEMORY_DOC_PREFIXES) for exp in experiences
    )
    if not touched:
        return ""
    from butler_intelligence.application.check_integrity import file_findings

    errors = [f.message for f in file_findings(Path(root)) if f.severity == "error"]
    if not errors:
        return ""
    shown = "; ".join(errors[:MAX_INTEGRITY_LINES]) + (" …" if len(errors) > MAX_INTEGRITY_LINES else "")
    return f"Butler: memory integrity ({len(errors)} error(s)) after editing ADRs/rules: {shown}"


def hotfix_reminder(cwd: str) -> str:
    """Hotfixes go to main and are merged straight back into develop; remind until they are."""
    from common import REPO_ROOT, load_agents_guard

    policy = load_agents_guard("branch_policy.py")
    if policy is None:
        return ""
    return policy.hotfix_backmerge_reminder(policy.run_git(cwd or REPO_ROOT))


def milestone_edited(experiences: list) -> bool:
    """Phase loop trigger: this session changed the milestone checklist."""
    return any(
        exp.kind.value == "tool_use" and exp.attr("tool") in WRITE_TOOLS and exp.attr("path") == MILESTONES_PATH
        for exp in experiences
    )


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    ctx = hook_context()
    captured = capture_hook_event(ctx, payload)
    session = captured[0].session_id if captured else str(payload.get("session_id") or "")
    experiences = ctx.experiences.for_session(session) if session else []
    areas = unverified_areas(experiences)
    reminders = (
        CONSOLIDATE_HINT if milestone_edited(experiences) else "",
        hotfix_reminder(str(payload.get("cwd") or "")),
        integrity_reminder(experiences, REPO_ROOT),
    )
    reminder = " ".join(r for r in reminders if r)
    if not areas:
        if reminder:
            emit({"systemMessage": reminder})  # advisory only: never blocks
        return
    hints = "; ".join(f"{a} → `{VERIFY_HINTS[a]}`" for a in areas)
    message = f"Butler: edits in {', '.join(areas)} have no test run since. Verify: {hints}"
    enforce = os.environ.get(ENV_ENFORCE, "").strip() == "1"
    if enforce and not payload.get("stop_hook_active"):
        emit({"decision": "block", "reason": message})
    else:
        emit({"systemMessage": " ".join(part for part in (message, reminder) if part)})


if __name__ == "__main__":
    sys.exit(run(handle))
