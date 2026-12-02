---
name: butler-session-reflection
description: >-
  Summarize an agent session from captured metadata (tools used, files touched,
  failures, test runs, guard denials) and file knowledge candidates for human
  review. Use at the end of a substantial workblock, after a painful debugging
  session, or when asked "what did we learn?".
---

# Butler Session Reflection

Turns redacted session experiences into a `Reflection`, and optionally into **candidates**. It never produces approved knowledge.

## Composed Tools & Relationships
- **Backed by:** `butler_intelligence.application.reflect_session`.
- **Automatic path:** `.claude/hooks/session_end.py` reflects and proposes; `pre_compact.py` snapshots without proposing.
- **Hands off to:** `butler-memory-curation` (human review), `butler-regression-learning` (regression candidates), `butler-agent-evaluation` (health trends).

## Heuristics (deterministic)
| Signal in one session | Candidate |
|---|---|
| A test suite failed, then passed | `regression/<suite>` |
| The same guard denial hit 2 or more times | `pitfall/guard-<reason>` |
| The same command failed 2 or more times | `pitfall/command-<cmd>` |

## Steps
1. Find the session id: it's in hook payloads, or run `butler-intel --json health` across recent activity.
2. Reflect without proposing, to preview:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json reflect <session-id> --no-propose
   ```
3. Reflect and propose candidates:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json reflect <session-id>
   ```
4. Add the judgment the heuristics can't make. If the session revealed a durable rule or decision, propose it explicitly with evidence (see `butler-memory-curation`).
5. Tell the user how many candidates await review. Don't approve them.

## Validation
- Exit code `0`. Proposals that collide with active keys are skipped, because a human already captured that lesson.
