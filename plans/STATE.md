# Butler — Agent State

- **Last updated:** `2026-12-04T16:50:24+10:30`
- **Current workblock:** Restoring the planning corpus to git, backing up the business corpus to its own private repository, and triaging dangling commits. Documentation and repository hygiene only; no product code changed.

## Git state

- `develop` is at `9483425`, previously 6 commits ahead of `origin/develop`; this workblock adds the plan-corpus commit and its merge, then pushes.
- `main` is at `2d9e68f` and is intentionally not synced. `main` receives only what `develop` already has, and only when the person instructs it.
- Working tree is clean apart from this workblock's own changes.

## Work blocks

- **Chrome popup simplification — closed.** `578e097` split the popup home into `HomeScreen`, added the Node 26.14.0 `.nvmrc` and `engines` pin, pointed both CI workflows at `node-version-file`, and updated `CLAUDE.md`, `README.md` and `core/chrome/AGENTS.md`. Progress logged at `35c5f24`, merged at `59f6370`. The owning session removed its worktree after landing the work.
- **Pre-tool guard test isolation — closed.** `55b4475`, logged at `9729609`, merged at `9483425`.
- **Initial-verticals checkpoint — closed.** `3b8c94b` and `fa37a7f` are ancestors of `develop`; the local backup branch was deleted after the merge, so it no longer exists and is not needed.
- **Supervisor S0–S9 — closed.** Constitution through slice acceptance and the S9 known gaps are all in `develop` (`0e4a5e8` … `4dcd1a5`).
- **`origin/feat/m3-chrome-extension` — parked.** One WIP commit (`cd0eaa2`, ~9k lines of session controller and tiered e2e tests) deliberately saved, now far behind `develop`. Not merged.

## Planning corpus

- `plans/GOALS.md` and `plans/MILESTONES.md` are restored from `91092ae^`, the last commit that contained them.
- `plans/` is no longer gitignored. All 37 plan documents are tracked, including `STATE.md`, `ROADMAP.md`, `STACK.md`, `plans/macos/`, `plans/chrome/` and `plans/workflow-mirror/`.
- This closes the repo-wide `governance-check` failure: a clean CI checkout can now read both files the gate requires. The gate itself has not been re-run in this workblock.
- **Known follow-up:** `MILESTONES.md` predates most of the delivered work. Its `M1`–`M6` status markers were accurate when written and have not been refreshed; treat `PROGRESS.md` and `ROADMAP.md` as the current record until it is updated.

## Business corpus

- `biz/` remains ignored by this repository (`biz/` in `.gitignore`).
- It is now its own private repository: [`sensai-0x0/butler-business`](https://github.com/sensai-0x0/butler-business), first commit `8cf40e9`. Ten marketing documents plus a root README that records the split and the one cross-repository link.

## Verification carried over from the previous workblock

Swift 522 tests in 116 suites; full Python runtime suite + ruff; Chrome 323 Vitest tests; engineering-intelligence suite + ruff; config `--check` and 34 tests; contracts, registry and bridge framing; macOS/Chrome guardrails; security audit PASS (1485 tracked files). These ran against `9483425` before the documentation changes in this workblock.

## Next steps

- Triage the dangling commits before any `git gc --prune=now`; nothing has been pruned.
- Refresh `MILESTONES.md` status against `PROGRESS.md`.
- Decide the fate of `origin/feat/m3-chrome-extension`: finish, archive, or delete.
- Sync `main` only when the person instructs it.
