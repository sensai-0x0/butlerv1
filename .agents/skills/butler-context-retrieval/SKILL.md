---
name: butler-context-retrieval
description: >-
  Retrieve human-approved Butler engineering knowledge (rules, ADR decisions,
  pitfalls, regressions, runbooks) relevant to a task, file path, or question.
  Use before starting work in an unfamiliar area, when a hook-injected context
  block looks relevant but truncated, or to check what the team already decided.
---

# Butler Context Retrieval

Queries the local `engineering-intelligence` store. Only **active, human-approved** knowledge is returned. Pending candidates never are.

## Composed Tools & Relationships
- **Backed by:** `engineering-intelligence` (`butler_intelligence.application.retrieve_context`), BM25 plus confidence, scope, and recency ranking.
- **Automatic path:** `.claude/hooks/session_start.py` (standing rules) and `prompt_context.py` (per prompt) inject the same block automatically.
- **Feeds:** `butler-task-planning` (constraints section) and `butler-adr-lifecycle` (check for an existing decision before drafting one).

## Steps
1. Retrieve ranked items for a task, optionally scoped to a path:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json retrieve "bridge frame size limit" --path core/macos/Sources/ButlerBridgeHost/
   ```
2. Print the exact context block that hooks inject:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence retrieve "chrome permissions" --context
   ```
3. Read the full body and lineage of one key:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json knowledge --key rule/mv3-permissions --verbose
   ```
4. **Verify before relying on it.** Knowledge is guidance and can be stale. If the current code contradicts it, trust the code and propose a supersession through `butler-memory-curation`.

## Validation
- Exit code `0`. An empty result means nothing approved matches; it isn't an error.
