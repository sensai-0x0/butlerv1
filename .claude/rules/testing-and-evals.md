# Testing and Evals

- **TDD by default.** Write the failing test first, make it pass, then refactor. Aim for 80% or more coverage per package. `engineering-intelligence` enforces it with `fail_under = 80`.
- **Use the commands each surface already defines.**
  - Chrome (`core/chrome/workflow-mirror/`, bun only): `bun run lint && bun run typecheck && bun run test`, then `bun run test:e2e` for popup and extension flows.
  - macOS: `python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests` (wraps `swift test`).
  - Contracts and bridge: `check_contracts.py`, `bridge_doctor.py --frame-selftest`.
  - Engineering intelligence: `cd engineering-intelligence && uv run --group dev pytest --cov`.
  - Everything: `python3 .agents/skills/butler-verify-gate/scripts/run_gate.py`.
- **Deterministic tests only.** Inject the clock and filesystem, and use no real network. Fixture workspaces must be isolated.
- **Fix the implementation, not the test,** unless the test is wrong. If it is, say so explicitly.
- **Regressions get a guard.** Every fixed bug gets a test that fails without the fix. The `butler-regression-learning` skill files it as a `regression/*` candidate.
- **Evals gate retrieval and agent quality.** Add a JSONL case to `engineering-intelligence/evals/` when you add or supersede knowledge that agents should find. `butler-intel eval` exits 2 below threshold or on a regression greater than 0.05 against the previous run.
- `stop_check.py` reminds you when guarded areas were edited after the last test run. Run the suggested command before declaring the work done.
