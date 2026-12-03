# AGENTS.md

Instructions for AI coding and research agents working in the **Butler / Workflow Mirror** repository.

## 1. Repository Map

- [docs/processed/](file:///Users/nullzero/Metacogna/butler/docs/processed) — Canonical source product vision, UX research, build report, and VS Code MVP architecture specs; [docs/marketing-guide.md](file:///Users/nullzero/Metacogna/butler/docs/marketing-guide.md) — Developer/EA go-to-market, community, PMF, and open-source strategy.
- [docs/engineering-intelligence/](docs/engineering-intelligence/README.md) — The system as built: architecture, memory model, governance, retrieval, evaluation, ADRs (`adr/`) and runbooks (`operations/`). Authoritative over `analysis/` where they differ.
- [shared/bridge/](shared/bridge/README.md) — butler-bridge protocol source of truth (envelope, payload schemas, shared fixtures).
- [analysis/](file:///Users/nullzero/Metacogna/butler/analysis) — Synthesized MVP goals, positioning, extension steps, macOS startup requirements, and architectures for macOS, Chrome MV3, and `butler-bridge`.
- [plans/GOALS.md](file:///Users/nullzero/Metacogna/butler/plans/GOALS.md) — Concise end-state product goals.
- [plans/ROADMAP.md](file:///Users/nullzero/Metacogna/butler/plans/ROADMAP.md) — Parent/child delivery roadmap synthesizing all milestones (`M0`–`M6`).
- [plans/STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md) — Optimal technology stack for macOS, Chrome MV3, and `butler-bridge`.
- [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md) — Ordered milestones (`M0`–`M6`) and acceptance checklists.
- [plans/PROGRESS.md](file:///Users/nullzero/Metacogna/butler/plans/PROGRESS.md) — Chronological engineering and planning log.
- [plans/STATE.md](file:///Users/nullzero/Metacogna/butler/plans/STATE.md) — Current project state snapshot (updated after every workblock).
- [core/macos/AGENTS.md](file:///Users/nullzero/Metacogna/butler/core/macos/AGENTS.md) & [core/chrome/AGENTS.md](file:///Users/nullzero/Metacogna/butler/core/chrome/AGENTS.md) — Platform-specific agent instructions (`core/chrome/PRD.md` for Chrome MV3 PRD).
- [plans/macos/](file:///Users/nullzero/Metacogna/butler/plans/macos) — Phased implementation plan (`README.md` + `phase-1`–`phase-4`) for the macOS companion app and `butler-bridge` host.
- [plans/chrome/](file:///Users/nullzero/Metacogna/butler/plans/chrome) — Phased implementation plan (`README.md` + `phase-1`–`phase-4`) for the Chrome MV3 extension.
- [.agents/rules/](file:///Users/nullzero/Metacogna/butler/.agents/rules) & [.agents/hooks.json](file:///Users/nullzero/Metacogna/butler/.agents/hooks.json) — Separated macOS and Chrome workspace rules and `PreToolUse`/CLI guardrail scripts.
- [.agents/skills/](file:///Users/nullzero/Metacogna/butler/.agents/skills) — Modular, composable agent skills and executable verification tools (`butler-contracts`, `butler-tool-registry`, `butler-bridge-dev`, `butler-macos-dev`, `butler-chrome-dev`, `butler-verify-gate`).
- [.agents/rules/bridge.md](.agents/rules/bridge.md) & [.agents/rules/engineering-intelligence.md](.agents/rules/engineering-intelligence.md) — `butler-bridge` transport/contract rules and agent-memory governance. Additional skills: `butler-context-retrieval`, `butler-session-reflection`, `butler-memory-curation`, `butler-adr-lifecycle`, `butler-regression-learning`, `butler-agent-evaluation`, `butler-security-audit`, `butler-task-planning`, `butler-phase-review`, `butler-memory-maintenance`, `memory-navigator` (CLI memory discovery). OSINT skills: `osint-tool-router`, `osint-username-sweep`, `osint-pivot-collector`.
- [.claude/](.claude) — Claude Code wiring: `settings.json` hooks (`.claude/hooks/*.py`, fail-open, reuse the `.agents/hooks` guards), domain subagents (`.claude/agents/`: `architect`, `macos-engineer`, `chrome-engineer`, `bridge-engineer`, `learning-engineer`, `evaluation-engineer`, `security-reviewer`, `ux-reviewer`, `mem-agent`), and always-loaded rules (`.claude/rules/`).
- [.agents/memory/](.agents/memory/AGENTS.md) — **Butler's memory model**: the six memory types (episodic, semantic, procedural, normative, hypothesis, task state), the five dimensions every record has (type, storage tier, lifecycle, authority, scope), and the three memory domains. Read [butlers-memory.md](.agents/memory/butlers-memory.md) before touching any memory.
- [docs/engineering-intelligence/memory-hierarchy/](docs/engineering-intelligence/memory-hierarchy/README.md) — The engineering memory hierarchy (working → episodic → reflective → candidate → knowledge) and the rules agents follow when reading or proposing memory.
- [engineering-intelligence/](engineering-intelligence/README.md) — Python package for dev-time agent memory on PostgreSQL (hooks stay stdlib-only): capture → reflect → propose → **human approve** → retrieve → evaluate. Separate from the product's learning store.
- [plans/AGENT-PROMPT.md](file:///Users/nullzero/Metacogna/butler/plans/AGENT-PROMPT.md) — Canonical Workflow Mirror PoC implementation prompt, concrete fixture, and tool risk/approval matrix.
- [plans/raw-project.md](file:///Users/nullzero/Metacogna/butler/plans/raw-project.md) — Unabridged Workflow Mirror PoC specification.
- [plans/workflow-mirror/](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror) — Functional decomposition of `raw-project.md` and `AGENT-PROMPT.md` (`README.md` + `01`–`11`) for targeted agent consumption.

## 2. Mandatory Progress Logging Rule

As the project evolves, **agents MUST append a concise entry to [plans/PROGRESS.md](file:///Users/nullzero/Metacogna/butler/plans/PROGRESS.md)** whenever completing meaningful work, finishing a milestone item, making an architectural decision, or changing implementation status.

After a workblock all agents MUST amend the ***plans/STATE.md*** file

- **Required format:** Start every bullet with an ISO-8601 local timestamp in brackets, followed by a bold short title and a concise summary of what changed, files touched, and milestone reference (if applicable):
  ```markdown
  - `[YYYY-MM-DDTHH:MM:SS+HH:MM]` **Short summary (`M#`):** What was built, changed, or verified, referencing relevant file paths.
  ```
- **Append chronologically** (oldest at top, newest at bottom). Never delete or rewrite prior timestamped entries except to fix an obvious typo in your own entry from the same session.
- **Run the phase loop when a milestone completes:** after checking off a milestone, run `uv run --project engineering-intelligence butler-intel consolidate --phase <milestone>` (skill `butler-phase-review`) and report its insights and candidates; never approve them yourself.
- **Check off completed items** in [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md) when a checklist item is genuinely verified and complete.

## 3. Git Branching Rule

- **Branch from `develop`:** All feature, fix, docs, and milestone branches **MUST** branch off `develop` (e.g., `git checkout -b feat/<name> develop`).
- **Protect `main`:** Never commit directly to `main`, and **only merge to `main` when explicitly instructed by the user**.
- **Work on a branch or worktree, tests first:** never edit while `develop` or `main` is checked out; write the test before the code; commit on the branch; merge into `develop`. `main` only receives what `develop` already has.
- **Hotfixes stay in their stream:** branch `hotfix/<name>` from `main`, push to `main`, then merge straight back into `develop`.
- **Enforcement:** `.agents/hooks/branch_policy.py`, used by the Claude Code guard (agents) and by `.githooks/` (everyone; enable with `git config core.hooksPath .githooks`). `develop` is minimal (no deletes or history rewrites); `main` is strict (merges only, fast-forward from `develop` or `hotfix/*`, clean tree, passing security audit). See `.claude/rules/collaboration.md`.

## 4. Core Product & Engineering Guardrails

Before proposing features or writing code, verify alignment with [plans/GOALS.md](file:///Users/nullzero/Metacogna/butler/plans/GOALS.md), [plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md), and [analysis/mvp-product-goals.md](file:///Users/nullzero/Metacogna/butler/analysis/mvp-product-goals.md):

1. **Reveal, then decide:** Never steal focus, hijack `Tab` or typing, auto-execute high-risk writes, or add unsolicited popups/toasts on passive invalidation. Treat all LLM output as a proposal, never directly executable instructions.
2. **Off the keystroke path & minimal capture:** Do not run rule evaluation or DOM/file scanning synchronously on typing/input/IME composition events. Never inject persistent wrapper DOM nodes into editable text. Never passively monitor the screen, clipboard, microphone, or broad browser tabs.
3. **Strict authority & schema gates:** Only invoke allow-listed tools registered with typed schemas; validate all arguments before execution; call `database.describe_schema` before mapping or writing; attach idempotency keys and pre-write rollback snapshots; require explicit human approval for writes and external effects.
4. **Local-first, default-off learning & auditability:** Keep observed transitions, taught routines, and authorized permissions separate. Store credentials in macOS Keychain and workflow memory locally on macOS; never log raw credentials, source code, full page contents, or keystrokes; log every plan, tool call, approval, rejection, edit, and rollback.
5. **Scope discipline:** Respect the active milestone in [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md). Build the local workflow engine and first end-to-end vertical (`Meeting note to project update`) before workflow discovery; do not implement generic cross-site DOM automation, email sending, payments, or record deletion in v1.
