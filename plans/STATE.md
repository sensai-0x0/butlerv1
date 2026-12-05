# Butler — Agent State

- **Last updated:** `2026-12-05T19:43:04+10:30`
- **Current workblock:** Refreshing the root agent guide and archiving completed Supervisor memory plans. Documentation and repository hygiene only.

## Git state

- This documentation work branched from `develop` at `2a9da24`, which includes the planning-corpus restore.
- `main` remains at `2d9e68f`. Sync it only on explicit instruction.

## Work blocks

- **Chrome popup simplification — closed.** `578e097` split the popup home into `HomeScreen`, added the Node 26.14.0 `.nvmrc` and `engines` pin, pointed both CI workflows at `node-version-file`, and updated `CLAUDE.md`, `README.md` and `core/chrome/AGENTS.md`. Progress logged at `35c5f24`, merged at `59f6370`. The owning session removed its worktree after landing the work.
- **Pre-tool guard test isolation — closed.** `55b4475`, logged at `9729609`, merged at `9483425`.
- **Initial-verticals checkpoint — closed.** `3b8c94b` and `fa37a7f` are ancestors of `develop`; the local backup branch was deleted after the merge, so it no longer exists and is not needed.
- **Supervisor S0–S9 — closed.** Constitution through slice acceptance and the S9 known gaps are all in `develop` (`0e4a5e8` … `4dcd1a5`).
- **`origin/feat/m3-chrome-extension` — parked.** One WIP commit (`cd0eaa2`, ~9k lines of session controller and tiered e2e tests) deliberately saved, now far behind `develop`. Not merged.

## Planning corpus

- `plans/GOALS.md` and `plans/MILESTONES.md` are restored from `91092ae^`, the last commit that contained them.
- `plans/` is tracked. The root [agent guide](../AGENTS.md) indexes the active plans, directory rules, and current guides.
- The [Supervisor memory plans](../.archive/plans/supervisor/) are archived. Both implementations are described in the [Supervisor memory runbook](../docs/supervisor/MEMORY-LOOPS.md) and accepted in ADR-0027 and ADR-0028.
- The plan-corpus restore gives clean checkouts both planning files previously missing from the governance gate.
- **Known follow-up:** `MILESTONES.md` predates most of the delivered work. Its `M1`–`M6` status markers were accurate when written and have not been refreshed; treat `PROGRESS.md` and `ROADMAP.md` as the current record until it is updated.

## Business corpus

- `biz/` remains ignored by this repository (`biz/` in `.gitignore`).
- It is now its own private repository: [`sensai-0x0/butler-business`](https://github.com/sensai-0x0/butler-business), first commit `8cf40e9`. Ten marketing documents plus a root README that records the split and the one cross-repository link.

## Verification

- Guide check passed for 88 links, all 24 scoped instruction files, and the active plan inventory. `git diff --check` passed.
- The default Butler verification gate passed with Python 3.12. All 15 targeted Supervisor maintenance and memory-agent tests passed.

## Verification carried over from the previous workblock

Swift 522 tests in 116 suites; full Python runtime suite + ruff; Chrome 323 Vitest tests; engineering-intelligence suite + ruff; config `--check` and 34 tests; contracts, registry and bridge framing; macOS/Chrome guardrails; security audit PASS (1485 tracked files). These ran against `9483425` before the documentation changes in this workblock.

## Next steps

- Triage the dangling commits before any `git gc --prune=now`; nothing has been pruned.
- Refresh `MILESTONES.md` status against `PROGRESS.md`.
- Decide the fate of `origin/feat/m3-chrome-extension`: finish, archive, or delete.
- Sync `main` only when the person instructs it.
