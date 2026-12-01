---
title: "Butler — Milestones"
---

# Butler Project Milestones

Tracking progression from initial product/UX specifications (`docs/processed/`) through the extension prototype, MVP, macOS host, Chrome extension, `butler-bridge`, and production cross-tool handoffs.

## M0: Product Analysis & Architecture Baseline — `DONE`
- [x] Synthesize product vision, UX research, and architecture specs in [docs/processed](file:///Users/nullzero/Metacogna/butler/docs/processed).
- [x] Document MVP product goals and positioning in [mvp-product-goals.md](file:///Users/nullzero/Metacogna/butler/analysis/mvp-product-goals.md) and [positioning.md](file:///Users/nullzero/Metacogna/butler/analysis/positioning.md).
- [x] Define extension build steps, macOS startup prerequisites, macOS/Chrome architectures, and `butler-bridge` protocol in [analysis/](file:///Users/nullzero/Metacogna/butler/analysis).
- [x] Establish `plans/GOALS.md`, `plans/MILESTONES.md`, `plans/PROGRESS.md`, and `AGENTS.md`.

## M1: VS Code Extension Prototype (`[PROTO]`)
- [ ] Scaffold single-module desktop JS VS Code extension (`butler.showSuggestion`, right-aligned `Butler · 1` status chip).
- [ ] Set up isolated two-file fixture (`src/checkout/totals.ts` -> `tests/checkout/totals.test.ts`, Auto Save disabled).
- [ ] Implement in-memory `epoch` invalidation, version-scoped `Dismiss suggestion`, `Escape` recovery, and `Open test file` (`{ preview: true }`).
- [ ] Pass all 7 keyboard-only smoke tests in a clean Extension Development Host.

## M2: VS Code Deterministic & Learned MVP (`[MVP]`)
- [ ] Refactor into modular TypeScript architecture (`host/`, `core/`, `rules/`, `learning/`) with unit tests using fake clock & filesystem.
- [ ] Implement deterministic `Open related test` layout probes (`tests/.../*.test.ts(x)` & `src/.../*.test.ts(x)`) with strict abstention and canonical path-containment `ActionRunner`.
- [ ] Implement opt-in `Open usual next file` learner (30s window, 14d/10-record bounded `workspaceState`, >= 4 obs, >= 3 same destination, >= 2 days, >= 75% share) + consent-generation deletion semantics and `butler.enabled` kill switch.
- [ ] Enforce Workspace Trust & local-only workspace guards; verify `p95 < 250 ms` cue / `< 150 ms` preview targets.
- [ ] Complete high-contrast, keyboard, and screen-reader QA; package local `.vsix`; run 8-user formative evaluation (`>= 6/8` unaided discovery/interpretation).

## M3: macOS Host Application Foundation
- [ ] Bootstrap signed, notarized `LSUIElement` macOS app (Hardened Runtime) with `ButlerCore` (pure Swift state machine/rules) and `MacHostAdapter`.
- [ ] Implement quiet `NSStatusItem` (`Butler · 1`) and non-focus-stealing keyboard `NSPanel` preview (`Esc` restores prior app focus).
- [ ] Implement `SafeValidator`, bounded `ActionRunner`, serialized local profile store, and non-synced consent marker (zero intrusive TCC prompts on startup).

## M4: Chrome Extension (MV3) & `butler-bridge`
- [ ] Build Chrome MV3 extension (Service Worker controller, toolbar badge + popup preview, minimal off-keystroke content script, CSS Custom Highlight API, WCAG 2.2 `1.4.13` / `2.5.8` compliance).
- [ ] Build `butler-bridge-host` Native Messaging helper + `BridgeServerActor` (`0600` UID-verified `bridge.sock` in `~/Library/Application Support/Butler/`) with Chrome Native Messaging manifest registration.
- [ ] Wire typed bridge envelopes (`hello`, `context_event`, `candidate_offer`, `preview_decision`, `execute_action`, `consent_update`), generation/TOCTOU checks, and `butlerInitiated` anti-self-training guard.

## M5: Generation 2 & Generation 3 Expansion (`[PROD]`)
- [ ] Add explicit `Butler: Inspect Selection` command and multi-candidate review queue (companion view / Chrome Side Panel).
- [ ] Add plain-language routine teaching (Gen 2) with explicit read-back of trigger, scope, and effect.
- [ ] Add diff-gated local edits (`Apply local edit`) and bounded cross-tool handoffs (`Preview workflow` showing steps, destinations, data leaving machine, and irreversibility before separate approval).
