# AGENTS.md

Instructions for coding and research agents working in Butler / Workflow Mirror. Start with the scoped instructions for the files you are changing, then use the guides and plans below for context.

## 1. Repository map

### Rules and agent tooling

| Area | Scoped instructions | Workspace and Claude Code rules |
| --- | --- | --- |
| macOS | [Host and core](core/macos/AGENTS.md), [Butler bar](core/macos/desktop-popup/AGENTS.md) | [macOS](.agents/rules/macos.md), [Claude scope](.claude/rules/macos.md) |
| Chrome MV3 | [Chrome extension](core/chrome/AGENTS.md) | [Chrome](.agents/rules/chrome.md), [Claude scope](.claude/rules/chrome.md) |
| macOS–Chrome bridge | [Protocol and fixtures](shared/bridge/README.md) | [Bridge](.agents/rules/bridge.md), [Claude scope](.claude/rules/bridge.md) |
| Product intelligence | [Python runtime](core/intelligence/AGENTS.md) | [Intelligence runtime](.agents/rules/intelligence.md), [Claude scope](.claude/rules/intelligence-runtime.md) |
| Supervisor | [Python service](core/intelligence/supervisor/AGENTS.md), [Swift host](core/macos/Sources/ButlerIntelligenceHost/Supervisor/AGENTS.md) | [Supervisor](.agents/rules/supervisor.md), [Claude scope](.claude/rules/supervisor.md) |
| Engineering memory | [Memory instructions](.agents/memory/AGENTS.md) | [Engineering intelligence](.agents/rules/engineering-intelligence.md), [Claude scope](.claude/rules/engineering-intelligence.md), [memory governance](.claude/rules/memory-governance.md) |

- More specific directory instructions take precedence. Report conflicting instructions or discrepancies between code and an accepted ADR. Use accepted ADRs for design decisions and verified code and tests for current behavior. Start with [collaboration](.claude/rules/collaboration.md), [architecture](.claude/rules/architecture.md), [security](.claude/rules/security.md), and [testing and evaluation](.claude/rules/testing-and-evals.md) as applicable.
- Use the relevant [repository skills](.agents/skills/) for planning, platform development, contracts, tooling, verification, and governed memory. Claude Code setup, domain agents, and shared hook guards live in [CLAUDE.md](CLAUDE.md), [.claude/agents/](.claude/agents/), [.claude/settings.json](.claude/settings.json), and [.agents/hooks.json](.agents/hooks.json).
- Before reading, designing, or changing a memory store, read the [memory model](.agents/memory/butlers-memory.md), [memory decisions](.agents/memory/BUTLERS_MEMORY.md), and [engineering memory hierarchy](docs/engineering-intelligence/memory-hierarchy/README.md). Keep product, engineering, and Supervisor memory in their own stores. Agents may propose changes to governed knowledge. Approval, rejection, and retirement are human decisions.

### Guides and plans

| Topic | Where to start |
| --- | --- |
| Delivery and status | [Goals](plans/GOALS.md), [roadmap](plans/ROADMAP.md), [milestone acceptance](plans/MILESTONES.md), [stack](plans/STACK.md), [state](plans/STATE.md), and [progress](plans/PROGRESS.md). Cross-check older milestone and roadmap boxes against the progress log and current implementation. |
| Product and Workflow Mirror | [Product vision, UX research, and VS Code MVP source specs](docs/processed/), [MVP product goals](analysis/mvp-product-goals.md), [product and platform analyses](analysis/), and the [Workflow Mirror functional spec index](plans/workflow-mirror/README.md). |
| macOS | [macOS PRD](plans/macos/PRD.md), [phased plan](plans/macos/README.md), [task list](core/macos/task-list-macos.md), and [platform state](core/macos/STATE.md). |
| Chrome | [Chrome PRD](core/chrome/PRD.md), [phased plan](plans/chrome/README.md), [agent brief](core/chrome/AGENT-BRIEF.md), [task list](core/chrome/task-list-chrome.md), and [platform state](core/chrome/STATE.md). |
| Shared contracts and bridge | [Domain schemas](shared/schemas/README.md), [bridge protocol](shared/bridge/README.md), [bridge status](docs/engineering-intelligence/operations/bridge-status.md), and [bridge task plan](plans/tasks-bridge.md). |
| Guided Goals | [Architecture and current behavior](docs/engineering-intelligence/goals.md), [blueprint runbook](docs/engineering-intelligence/operations/goal-blueprints.md), and [product proposal](plans/butler-guided-goals.md). |
| Product intelligence runtime | [Runtime package guide](core/intelligence/README.md), [architecture, protocol, providers, security, and evaluation](docs/intelligence-runtime/), [LLM implementation proposal](docs/llm-implementation.md), and [delivery steps](docs/llm-steps.md). |
| Supervisor | [Service guide, authority, threat model, and process log](docs/supervisor/README.md), [memory and maintenance runbook](docs/supervisor/MEMORY-LOOPS.md), and the [strategic dossier](plans/supervisor-strategic-dossier.md) and [task decomposition](plans/supervisor-agent-tasks.md). The Supervisor docs map those proposals to Butler's implementation. |
| Engineering intelligence | [System guide](docs/engineering-intelligence/README.md), [ADR index](docs/engineering-intelligence/adr/README.md), [agent-memory package](engineering-intelligence/README.md), [intelligence foundation proposal](docs/intelligence-layer.md), and [engineering memory plans](plans/memory/). |
| Operations and evaluation | [Runbooks](docs/engineering-intelligence/operations/README.md) for verification, setup, sync, environments, logging, and training. See also the [observability proposal](docs/observability.md) and [model training and reports](mlOps/README.md). |
| UX and design | [Interaction guide](docs/butler-uiux.md), [UX task plan](docs/task-uiux.md), [recommendations](docs/uiux-recommendations.md), [design system](design/design-system.md), [style guide](design/styles.md), [approved prototypes](design/prototypes/README.md), [landing page brief](design/landing-page-prompt.md), and [shared token source](shared/design/README.md). |
| Go-to-market | [Marketing guide](docs/marketing-guide.md) for positioning, community, open source, and pilot strategy. |
| Research plugin | [Sensai OSINT plugin guide](plugins/sensai-osint/README.md) and [ethics rules](plugins/sensai-osint/ETHICS.md). |

Use `.archive/` for completed historical material that has current guidance elsewhere. Keep active rules, runbooks, and plans with open work at their current paths.

## 2. Progress and milestones

- Append an entry to [plans/PROGRESS.md](plans/PROGRESS.md) after meaningful work, a milestone item, an architectural decision, or an implementation status change. Update [plans/STATE.md](plans/STATE.md) after each workblock.
- Append entries in chronological order. Preserve prior entries, apart from obvious typos in your own entry from the same session. Use an ISO-8601 local timestamp and a short title. Name the paths changed or verified and the milestone when applicable.

  ```markdown
  - `[YYYY-MM-DDTHH:MM:SS+HH:MM]` **Short summary (`M#`):** What changed or was verified, with relevant paths.
  ```

- Check off [milestone items](plans/MILESTONES.md) when verified. After completing a milestone, run `uv run --project engineering-intelligence butler-intel consolidate --phase <milestone>` with the `butler-phase-review` skill. Report insights and candidates for human review.

## 3. Git workflow

- Branch feature, fix, docs, and milestone work from `develop`. Work on that branch or in a worktree. Write the failing test before changing behavior, verify the change, commit on the branch, and merge into `develop`.
- Keep `main` protected. Merge into it only when the user explicitly asks. Promotion from `develop` is fast-forward only and requires a clean tree and a passing security audit. Branch hotfixes as `hotfix/*` from `main` and merge them back into `develop` after the hotfix lands. Preserve `develop` history.
- [Branch policy](.agents/hooks/branch_policy.py) is enforced by the Claude Code guard and the repository Git hooks. Enable the Git hooks with `git config core.hooksPath .githooks`. Use the [verification runbook](docs/engineering-intelligence/operations/verify.md) and the `butler-verify-gate` skill before committing.

## 4. Product and engineering guardrails

Check the [product goals](plans/GOALS.md), [MVP scope](analysis/mvp-product-goals.md), and [evaluation and agent rules](plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md) before proposing features or changing behavior.

1. **Reveal, then decide.** Keep focus and typing with the user. Preserve normal `Tab` behavior. Avoid unsolicited popups or toasts on passive invalidation. Treat every model result as a proposal and require approval for high-risk writes.
2. **Minimal capture off the keystroke path.** Defer rule evaluation and DOM or file scans past typing, input, and IME composition. Keep editable text free of persistent DOM wrappers. Passive capture of the screen, clipboard, microphone, or broad browser tabs is out of scope.
3. **Typed authority and schema gates.** Invoke only allow-listed, registered tools with validated arguments. Call `database.describe_schema` before mapping or writing. Attach idempotency keys and pre-write rollback snapshots. Require explicit human approval for writes and external effects.
4. **Local-first learning and audit.** Keep learning off by default and observed transitions, taught routines, and authorized permissions separate. Store credentials in macOS Keychain and workflow memory locally on the Mac. Audit plans, tool calls, approvals, rejections, edits, and rollbacks while keeping raw credentials, source code, full page contents, and keystrokes out of logs.
5. **Scope discipline.** Use the milestone acceptance criteria. The Workflow Mirror PoC sequences the local workflow engine and the first end-to-end vertical (`Meeting note to project update`) before workflow discovery. Generic cross-site DOM automation, email sending, payments, and record deletion are outside v1. Follow accepted ADRs for explicitly approved product scope.
