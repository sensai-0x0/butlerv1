# Collaboration

- **Sources of truth, in order:** directory `AGENTS.md` files, then root `AGENTS.md` and `CLAUDE.md`, then `.agents/rules/*`, then `.claude/rules/*`, then injected knowledge. When two of them conflict, the more specific one wins. Point out the conflict instead of silently picking one.
- **Workflow (enforced by `.agents/hooks/branch_policy.py`):**
  1. **Branch first.** Create a branch or worktree from the latest `develop` (`git fetch && git switch -c feat/<name> origin/develop`). Never edit or make ordinary commits while `develop` or `main` is checked out; the guard denies it (resolving a merge is fine).
  2. **Tests first.** Write the failing test, then the code. Committing source without tests makes the guard ask the user.
  3. **Commit** on the branch with conventional commits (`feat:`, `fix:`, `docs:`, and so on).
  4. **Merge into `develop`**, then sync `main` from `develop` only when the user says to. `main` only takes what `develop` already has.
  5. **Hotfixes stay in their stream:** branch `hotfix/<name>` from `main`, push it to `main`, then merge it straight back into `develop`. The Stop hook reminds you until it is.
- **Strictness:** `develop` is minimal (git hooks refuse only deleting it or rewriting its history). `main` is strict: merges only, fast-forward pushes of work already on `develop` (or from `hotfix/*`), a clean tree and a passing security audit. Git hooks live in `.githooks/` (enable with `git config core.hooksPath .githooks`). Agents never use `--no-verify`, `BUTLER_BRANCH_POLICY=off` or `core.hooksPath`; the guard denies them.
- **Logging:** after meaningful work, add a timestamped bullet to `plans/PROGRESS.md` and update `plans/STATE.md`, following AGENTS.md §2. `plans/` is gitignored and may be missing in a fresh worktree. If it is, say so; don't create stand-ins.
- **Subagents** live in `.claude/agents/`. Delegate by domain: `macos-engineer`, `chrome-engineer`, `bridge-engineer`, `learning-engineer`, `evaluation-engineer`, `security-reviewer`, `ux-reviewer`, `architect`, and `mem-agent` for memory review and navigation. A subagent's report is a proposal until the main agent verifies it.
- **Skills** live in `.agents/skills/` and are composable. Prefer invoking a skill's script over re-implementing its checks.
- **Ask before** destructive, outward-facing, or hard-to-reverse actions: pushing, publishing, deleting, signing, or changing permissions. Report outcomes faithfully. If checks failed or were skipped, say so.
