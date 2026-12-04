# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

Butler is a "Grammarly for workflows" engine: it notices the workflows a user repeats (across IDEs, harnesses like Claude Code, LLM chats, and document writing) and offers the right next step just in time — a quiet cue, a reason on request, and an explicit choice before anything happens.

Code lives in `core/` (see `README.md`, `AGENTS.md`, and each `core/*/AGENTS.md`, which take precedence for their directory):

- `core/macos/` — Swift `Butler.app` (owns planning, memory, consent) plus `butler-bridge-host`.
- `core/chrome/workflow-mirror/` — WXT + React 19 + Tailwind v4 MV3 extension: compact popup (Listening ⇄ Building), runtime-registered presence cursor on user-granted sites, settings mirrored from the Mac app over `butler-bridge`.
- `shared/schemas/` — canonical JSON Schemas for domain entities; TS/Swift types mirror them.
- `shared/bridge/` — the butler-bridge protocol: envelope, message catalogue, closed payload schemas, and golden fixtures that both apps' conformance tests run. Read its README before touching any bridge message.
- `shared/design/` — design tokens that generate both apps' themes.
- `docs/engineering-intelligence/` — how the system works as built: architecture, memory model, governance, retrieval, evaluation, ADRs, and operations runbooks. Start at its README; update the relevant doc (and add an ADR for hard-to-reverse decisions) when behaviour changes.
- `docs/processed/*.md` — Markdown conversions of the design PDFs in `docs/` (OCR'd tables may be garbled; cross-check the PDF).

Chrome extension commands (run in `core/chrome/workflow-mirror/`, bun only; Vitest and Playwright need Node 26.14.0, pinned in its `.nvmrc`, so run `nvm use` first):

```sh
bun install            # also runs `wxt prepare`
bun run dev            # WXT dev build with reload
bun run build          # production MV3 bundle in .output/chrome-mv3
bun run lint && bun run typecheck
bun run test           # Vitest unit tests (src/**/*.test.ts)
bunx vitest run src/core/presence.test.ts -t "learns transitions"   # single test
bun run test:e2e       # build + Playwright: loads the unpacked extension, drives the popup
bun run tokens         # python3 shared/design/build_tokens.py: regenerate themes (lint fails if stale)
```

Design tokens: `shared/design/tokens.json` is the single source for colours, spacing, radii, type, motion and sizes, with WCAG contrast pairs. `shared/design/build_tokens.py` (also `bun run tokens`) writes `src/ui/tokens.generated.{css,ts}` and `core/macos/Sources/ButlerMacHost/UI/Generated/DesignTokens.swift`, and fails on a contrast violation. Never edit generated files. Controls come from the shared primitives: `src/ui/primitives.tsx` in Chrome, `UI/Components/ButlerPrimitives.swift` on the Mac.

Guided Goals (see `docs/engineering-intelligence/goals.md`): `swift test --filter "Goal|Blueprint|Document|Capability|DraftRubric"` in `core/macos/`; `uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py --check` from the root (never edit `Resources/Blueprints/*.json`); opt-in live eval `BUTLER_LIVE_MODEL=1 swift test --filter LiveModelEvalTests`.

macOS (in `core/macos/`): `swift build`, `swift test`, `swift test --filter BridgeContract` (shared fixtures), `swift test --filter BridgeSyncTests`. The Butler bar (`core/macos/desktop-popup/`, target `ButlerQuickBar`, ADR-0025): `swift test --filter "QuickBar|DoubleControl"`; `BUTLER_QUICKBAR_FIXTURE=1` shows sample data in DEBUG; guard tests run with `python3 -m unittest discover -s .agents/hooks/tests` from the root. `BUTLER_SCREENSHOTS=<dir> bun run test:e2e` saves popup screenshots for design review. The glass panel (Glass & Enso, `Sources/ButlerMacHost/UI/Glass/`) is the menu-bar surface; its Focus mode hosts the Studio. `swift test --filter "Glass|EnsoMenuBar"`; `BUTLER_GLASS_SNAPSHOTS=<dir> swift test --filter GlassSnapshot` renders every view in light and dark; in a DEBUG build `BUTLER_GLASS_FIXTURE=1 BUTLER_GLASS_SHOW=now|why|ask|routines|goals|chrome|privacy|focus` opens it with a sample suggestion.

Models (in `mlOps/`, uv): `uv run python -m butler_ml.train` trains and ships the workflow recognizer into the extension; `uv run pytest -q`. Results in `mlOps/reports/REPORT.md`.

Bridge sync: besides consent, Chrome sends `activity_sync` (revisioned runs; site and workflow names only, never URLs) and `workflow_draft` (an outbox resent on reconnect until the Mac replies `workflow_draft_ack` with `accepted`). The Mac pushes `consent_update` to connected clients when the user changes it there. The contract is `shared/bridge/` (see its README); Zod lives in `src/contracts/bridge.ts`, Swift in `Sources/ButlerCore/Contracts/BridgePayload*.swift`.

From the repo root, `python3 .agents/hooks/chrome-guard.py --scan core/chrome` enforces the MV3 guardrails.

Environments and secrets (see `docs/engineering-intelligence/operations/environments.md`, ADR-0029): non-secret per-environment settings live in `config/defaults.yaml` + `config/<env>.yaml`. Regenerate the Swift/TS/JSON outputs with `uv run --with pyyaml --with jsonschema python3 shared/config/build_config.py` (`--check` in CI; never edit generated files). For secret setup, run `python3 shared/config/butler_env.py instructions --env <development|staging|production>`, and use `check --env <env>` to test presence without printing values. Chrome builds per mode: `bun run dev` / `bun run build:staging` / `bun run build`. Logging conventions are in `docs/engineering-intelligence/operations/logging.md`.

Agent tooling (see `.agents/rules/engineering-intelligence.md`):

```sh
# .claude/settings.json hooks inject human-approved knowledge, guard writes/commands, and capture metadata.
# Kill switches: BUTLER_INTEL_DISABLED=1 (memory off, guards on), BUTLER_HOOKS_DISABLED=1 (all hooks off).
# Memory hierarchy (read before touching agent memory): docs/engineering-intelligence/memory-hierarchy/README.md
# Engineering memory is PostgreSQL (ADR-0011, docs/engineering-intelligence/adr/): set BUTLER_INTEL_DATABASE_URL, then `uv run butler-intel init`.
# Runbook: docs/engineering-intelligence/operations/intelligence-postgres.md. Hooks only journal + read the snapshot.
cd engineering-intelligence && uv run butler-intel --help    # retrieve / propose / candidates / eval / health / memory / flush / import-sqlite / task / hypothesis / normative / export-ocel
# Typed records + links, authority-first retrieval (ADR-0026). Integrity and quality: `butler-intel check`, `butler-intel eval-memory evals/memory.jsonl` (both exit 2).
# Three loops (ADR-0013, docs/engineering-intelligence/adr/): `butler-intel decide` each real decision (fast); session end is automatic; `butler-intel consolidate --phase <M>` when a milestone completes.
cd engineering-intelligence && uv run --group dev pytest --cov                   # package tests (80% gate)
uv run --group dev pytest tests/test_cli.py -k full_review_flow                 # single test
python3 .agents/skills/butler-security-audit/scripts/security_audit.py           # guards + secret scan + hook wiring
```

Agents may **propose** knowledge but never approve, reject, or retire it. Those are human-only and enforced in `governance/`.

Key docs, in reading order:
1. `butler-your-work-one-step-ahead.md` — product vision and the three generations.
2. `butler-architecture-guide.md` — the authoritative MVP build spec (modules, data contracts, state machine, thresholds, release gates).
3. `butler-ux-build-report-from-one-suggestion-to-a-production-system.md` — prototype build order and UX details, tagged `[PROTO]` / `[MVP]` / `[PROD]`.
4. `butler-inline-suggestions-without-breaking-flow*.md` — why the cue is a status-bar chip + picker rather than inline/gutter/Tab-style suggestions. The `-v2` file is a different export (Quartz, 10 pages) of the same-titled doc; prefer the non-v2 (original) text and use v2 for anything missing.

`[MVP]` items in the docs are specifications, not shipped features. `[PROD]` items are explicitly out of scope until the pilot shows a need.

## Product generations (scope guardrail)

1. **"That's where I was going."** — after a save, offer the related test file. Works with no history.
2. **"That's how I work."** — opt-in local learning of the usual next file; later, user-taught routines read back in plain language and confirmed once.
3. **"I didn't have to carry that between tools."** — bounded multi-step routines (run checks, draft an issue, never post). Direction only, not MVP.

Build Gen 1 first, then Gen 2. Don't add interfaces for Gen 3 capabilities (shell/task execution, PR/issue actions, sync) until asked.

**Exception (ADR-0014, ADR-0015 in `docs/engineering-intelligence/adr/`):** the product intelligence runtime (`core/intelligence/`, package `butler_runtime`) and cloud inference through it are in scope, but only behind a separate, off-by-default, revocable cloud-inference consent. Swift stays the only authority for credentials, storage, and tool execution. See `docs/intelligence-runtime/` and `.agents/rules/intelligence.md`.

**Guided Goals** (approved by the user on 2026-12-02; tasks in `plans/guided-goals-tasks.md`, ADRs 0008–0010 in `docs/engineering-intelligence/adr/`): blueprint-driven multi-stage goals in the Studio's Goals section. It runs in Swift `ButlerCore/Goals`, uses only on-device inference, user input and deterministic templates, and its only effect is an approved document export. Web research, cloud models, Chrome/bridge goal messages, and unattended execution stay out of scope.

**Supervisor (ADR-0020 to ADR-0023 in `docs/engineering-intelligence/adr/`, Proposed):** the metacognitive Supervisor (`core/intelligence/supervisor/`, package `butler_supervisor`) is in scope, off by default, behind cloud consent. It is the one narrow exception to Swift-only storage: it owns `supervisor.sqlite` for supervisory data only. It never reads product memory, never holds provider keys, and never approves or promotes anything; Swift does that after Touch ID. See `docs/supervisor/` and `.agents/rules/supervisor.md`.

## MVP architecture (from the architecture guide)

A single TypeScript VS Code extension running in the desktop Extension Host. Two workflows — **Open related test** and **Open your usual next file** — share one two-step contract: **reveal** (`Butler · 1` status-bar chip or `butler.showSuggestion` command → one native Quick Pick) then **decide** (Open / Dismiss; Esc cancels without dismissing or teaching).

Planned modules and their boundaries:

| Module | Owns | Must not |
|---|---|---|
| `extension.ts`, `host/events.ts` | activation, subscriptions, save classification, config/editor adapters, disposal | contain rule logic or open files |
| `core/controller.ts`, `core/policy.ts` | single snapshot/candidate, generation counter, expiry, priority, suppression, dispatch | render UI or touch the filesystem |
| `rules/relatedTest.ts`, `rules/usualNext.ts` | deterministic candidate + evidence; unit-testable with fake FS/profile | display, persist, or cause effects |
| `learning/sampler.ts`, `learning/store.ts` | post-save transition sampling, bounded per-root history, schema validation, consent | infer from UI clicks or read source content |
| `host/safeFiles.ts`, `host/actionRunner.ts` | same-root path validation, final revalidation, the **only** editor-open effect | generate or rank candidates |
| `host/chip.ts`, `host/preview.ts` | chip, picker, typed selection, accessible errors | rank, learn, or navigate autonomously |

Core invariants that span modules:
- **Recommender proposes; action runner disposes.** The only allowed effect is `openExistingFile` via `showTextDocument(..., { preview: true })`. No shell, tasks, file writes, clipboard, network, or model calls.
- **Core is VS Code–free.** It sees normalized relative paths and opaque keys (`SourceSnapshot`, `Candidate`, `Evidence`, `PreviewChoice`, `OpenResult` — see the doc for exact types). Clock and filesystem are injected.
- **Generations invalidate stale async work.** Any source edit, editor switch, expiry, or settings/workspace change bumps the generation; old work may finish but cannot render or act. Cleanup is scoped by candidate ID.
- **One candidate at a time.** Related test wins over usual-next; same target shows once with the test reason.
- **Trigger only on explicit-class saves.** Match will-save marker to did-save by document+version; ignore Auto Save (AfterDelay/FocusOut). Never block saving.
- **Learning never trains on Butler's own actions** (picker open/cancel/dismiss/accept, or Butler-driven navigation).
- **Safe file resolution:** reject absolute/traversal/URI paths, resolve canonically, component-aware containment within the same workspace folder (nested roots, symlink escapes), regular files only. Revalidate after every await.
- Disabled in Restricted Mode, remote, virtual/web workspaces, and windows without a workspace. Multi-root identities are separate from day one.

Pilot defaults (tunable constants, not calibrated): 5 s save-event pairing, 750 ms evaluation deadline, 2 min candidate expiry, 30 s learning window; usual-next needs ≥4 of the latest 10 transitions in 14 days, ≥3 to the same target across ≥2 calendar days, ≥75% share; ≤100 source buckets/root, ≤10 records/bucket. Perf goals: p95 <250 ms save→chip, <150 ms activation→picker.

Related-test rule: `.ts`/`.tsx` under `src/` (excluding `.d.ts` and tests); probe only `tests/<path>/<name>.test.ts(x)` and `src/<path>/<name>.test.ts(x)`. Exactly one hit → suggest; zero, two, or an I/O error → abstain. No recursion or content parsing.

Privacy: learning is off by default and user-scoped (a repo setting can't enable it); `butler.enabled` is a separate kill switch. Profile lives in a versioned, root-partitioned `workspaceState` key, fail-closed on malformed data, deleted when learning is turned off (tracked via a consent generation). Never log, export, or send paths or code.

## Development

- Package manager: **bun** (per user's global instructions) — use `bun install`, `bun run <script>`, `bun test`.
- No `package.json` or scripts exist yet. When scaffolding, add scripts for build, lint, typecheck, unit tests (core/rules/learning with injected clock + FS), and Extension Development Host integration tests (`@vscode/test-electron`), then update this section with the real commands, including how to run a single test.
- Ship as a local `.vsix`; pin the minimum tested VS Code version. Keep one isolated fixture workspace per workflow plus one where both qualify. Cursor compatibility is a separate check, not part of the support claim.
- Release gates (trigger/relevance, keyboard flow, races/boundaries, learning/privacy, host/accessibility incl. a real screen reader) are listed in the architecture guide's "Release gates" table — treat them as the acceptance checklist.

## Regenerating the Markdown docs

PDFs were converted with `pymupdf4llm` via uv (no global install needed):

```sh
uv run --isolated --with pymupdf4llm python -I scripts/pdf2md.py docs
```

The script slugifies each PDF name into `docs/processed/<slug>.md` and adds a `title`/`source` frontmatter; a slug collision gets a `-v2` suffix.
