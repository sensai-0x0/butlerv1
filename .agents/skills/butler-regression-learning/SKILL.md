---
name: butler-regression-learning
description: >-
  Turn a fixed bug into a permanent guard: reproduce with a failing test, fix,
  record the test result, and propose a regression knowledge item so future
  agents see the pitfall. Use after fixing any bug, CI failure, or guardrail
  violation that could plausibly recur.
---

# Butler Regression Learning

A regression is learned only when it's **guarded by a test** and **recorded as knowledge**. A fix alone isn't enough.

## Composed Tools & Relationships
- **Calls:** `butler-memory-curation` (propose), the platform test runners, and `butler-intel ingest-tests` for JUnit XML.
- **Triggered by:** `butler-session-reflection`, which auto-drafts `regression/<suite>` when a suite fails and then passes in one session.
- **Verified by:** `butler-verify-gate`, `butler-agent-evaluation`.

## Steps
1. **Reproduce (RED).** Write the smallest test that fails for the bug's root cause, not its symptom:
   - Chrome: `cd core/chrome/workflow-mirror && bunx vitest run <file> -t "<name>"`
   - macOS: `swift test --package-path core/macos --filter <Test>`
   - Intelligence: `cd engineering-intelligence && uv run --group dev pytest -k <name>`
2. **Fix (GREEN)** with the minimal change, and re-run the test and its suite.
3. **Record the result.** Bash test runs are captured automatically by `post_tool_capture.py`. For JUnit output from CI or Xcode, run:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence ingest-tests path/to/junit.xml --suite chrome-unit
   ```
4. **Propose the lesson** with the guard test as evidence:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence propose --kind regression \
     --key regression/<area>-<short-name> --title "<what broke>" \
     --body "<root cause>. Guarded by <test id>. Watch for <trigger>." \
     --scope <area>/ --evidence test:<test-id> --evidence commit:<sha> --proposed-by agent:<name>
   ```
5. If the regression was a guardrail gap, propose a rule change to `.agents/rules/*` or a new pattern in `.agents/hooks/*-guard.py` for human review. Don't edit the guards silently.

## Validation
- The guard test fails without the fix and passes with it. Say so explicitly in your report.
