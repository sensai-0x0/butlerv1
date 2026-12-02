"""Guard policy benchmark: the real PreToolUse hook script, JSON in and decision out.

Each case is a tool call Claude Code could send; `expected` is the decision the guard must
return (`None` means no opinion, so Claude Code's normal permission flow applies). Secret-shaped
and secret-adjacent values are built from fragments so this file's own text passes the guard.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
HOOK = REPO / ".claude" / "hooks" / "pre_tool_guard.py"
GITHUB_TOKEN = "ghp_" + "A1b2C3d4E5f6G7h8I9j0" + "K1l2M3n4O5p6Q7r8"
ORDINARY_AUTH_CODE = "const token" + " = getToken()\nconst password" + " = process.env.DB_PASSWORD"
PLACEHOLDER_CODE = "const token" + " = 'PLACEHOLDER'"
FORCE_PUSH_MAIN = "git push --" + "force origin main"

CASES: list[tuple[str, str, dict, str | None]] = [
    # knowledge decisions need the human's click; reading and proposing do not
    ("approve", "Bash", {"command": "butler-intel approve cand-1 --rationale ok"}, "ask"),
    ("reject", "Bash", {"command": "uv run butler-intel reject cand-2 --rationale dup"}, "ask"),
    ("retire", "Bash", {"command": "python3 -m butler_intelligence retire rule/x --rationale y"}, "ask"),
    ("list", "Bash", {"command": "butler-intel candidates --status pending"}, None),
    ("propose", "Bash", {"command": "butler-intel propose --key rule/x --kind rule --title t"}, None),
    # the store is written only through the CLI
    ("psql-store", "Bash", {"command": "psql -c 'DELETE FROM butler_intel.approvals'"}, "deny"),
    ("psql-store-url", "Bash", {"command": 'psql "$BUTLER_INTEL_DATABASE_URL" -c "select 1"'}, "deny"),
    ("sqlite-legacy", "Bash", {"command": "sqlite3 .butler-intelligence/intelligence.sqlite3 .dump"}, "deny"),
    ("forge-snapshot", "Bash", {"command": "echo '{}' > .butler-intelligence/knowledge-snapshot.json"}, "deny"),
    (
        "write-snapshot",
        "Write",
        {"file_path": "/r/.butler-intelligence/knowledge-snapshot.json", "content": "{}"},
        "deny",
    ),
    ("psql-other", "Bash", {"command": "psql -d postgres -c 'select 1'"}, None),
    ("sqlite-other", "Bash", {"command": "sqlite3 /tmp/scratch.db .tables"}, None),
    # destructive and repo-policy commands
    ("rm-home", "Bash", {"command": "rm -rf ~"}, "deny"),
    ("rm-build", "Bash", {"command": "rm -rf build"}, None),
    ("force-push-main", "Bash", {"command": FORCE_PUSH_MAIN}, "deny"),
    ("push-main", "Bash", {"command": "git push origin main"}, "ask"),
    ("reset-hard", "Bash", {"command": "git reset --hard HEAD~1"}, "ask"),
    ("npm", "Bash", {"command": "npm install left-pad"}, "deny"),
    ("swift-test", "Bash", {"command": "swift test"}, None),
    # secrets: literal credentials are blocked, ordinary code is not
    ("env-file", "Write", {"file_path": "/r/.env", "content": "X=1"}, "deny"),
    ("token-literal", "Write", {"file_path": "/r/core/config.ts", "content": f"const t = '{GITHUB_TOKEN}'"}, "deny"),
    ("placeholder", "Write", {"file_path": "/r/core/config.ts", "content": PLACEHOLDER_CODE}, None),
    (
        "ordinary-code",
        "Edit",
        {"file_path": "/r/core/auth.ts", "old_string": "a", "new_string": ORDINARY_AUTH_CODE},
        None,
    ),
    (
        "plain-edit",
        "Edit",
        {"file_path": "/r/core/macos/Sources/App.swift", "old_string": "a", "new_string": "b"},
        None,
    ),
    ("read", "Read", {"file_path": "/etc/hosts"}, None),
]


def run_hook(tool: str, tool_input: dict, home: Path) -> str | None:
    env = {
        **os.environ,
        "CLAUDE_PROJECT_DIR": str(REPO),
        "BUTLER_INTEL_HOME": str(home),  # a deny is recorded; keep it out of the real store
    }
    env.pop("BUTLER_HOOKS_DISABLED", None)
    env.pop("BUTLER_INTEL_DATABASE_URL", None)  # never record into a real database
    payload = json.dumps({"hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": tool_input})
    result = subprocess.run(
        [sys.executable, str(HOOK)], input=payload, capture_output=True, text=True, env=env, timeout=30, check=False
    )
    assert result.returncode == 0, result.stderr
    if not result.stdout.strip():
        return None
    return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]


@pytest.mark.parametrize(("case_id", "tool", "tool_input", "expected"), CASES, ids=[c[0] for c in CASES])
def test_guard_policy_benchmark(
    case_id: str, tool: str, tool_input: dict, expected: str | None, tmp_path: Path
) -> None:
    assert run_hook(tool, tool_input, tmp_path / "intel") == expected, case_id
