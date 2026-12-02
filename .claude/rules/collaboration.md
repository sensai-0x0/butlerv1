# Collaboration

- **Sources of truth, in order:** directory `AGENTS.md` files, then root `AGENTS.md` and `CLAUDE.md`, then `.agents/rules/*`, then `.claude/rules/*`, then injected knowledge. When two of them conflict, the more specific one wins. Point out the conflict instead of silently picking one.
- **Branching:** branch from `develop` and never commit to `main`. Merge to `main` only when the user explicitly says to. Use conventional commits (`feat:`, `fix:`, `docs:`, and so on).
- **Logging:** after meaningful work, add a timestamped bullet to `plans/PROGRESS.md` and update `plans/STATE.md`, following AGENTS.md §2. `plans/` is gitignored and may be missing in a fresh worktree. If it is, say so; don't create stand-ins.
- **Subagents** live in `.claude/agents/`. Delegate by domain: `macos-engineer`, `chrome-engineer`, `bridge-engineer`, `learning-engineer`, `evaluation-engineer`, `security-reviewer`, `ux-reviewer`, `architect`. A subagent's report is a proposal until the main agent verifies it.
- **Skills** live in `.agents/skills/` and are composable. Prefer invoking a skill's script over re-implementing its checks.
- **Ask before** destructive, outward-facing, or hard-to-reverse actions: pushing, publishing, deleting, signing, or changing permissions. Report outcomes faithfully. If checks failed or were skipped, say so.
