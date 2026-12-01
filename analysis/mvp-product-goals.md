---
title: "Butler MVP Product Goals"
source_docs:
  - "../docs/processed/butler-your-work-one-step-ahead.md"
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md"
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
---

# Butler MVP Product Goals

## 1. Core Product Thesis

Butler is designed around a single thesis from [butler-your-work-one-step-ahead.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-your-work-one-step-ahead.md): **"We're not building another place to do work. We're making the tools you already use feel like they know how you work."**

Instead of prompting an AI assistant to take over a task, Butler's product arc spans three generations:

1. **Generation 1 — "That's where I was going."** Zero-setup, day-one usefulness. After a meaningful transition (e.g., saving `totals.ts`), a quiet cue (`Butler · 1`) appears without moving focus. Opening it reveals the exact next destination (`tests/checkout/totals.test.ts`) and a verifiable reason; pressing Enter navigates there.
2. **Generation 2 — "That's how I work."** Opt-in, local pattern recognition (e.g., noticing that saving `refunds.ts` is followed by opening `docs/release-checklist.md` in 3 of 4 recent observations) paired with teachable, inspectable routines confirmed in plain language.
3. **Generation 3 — "I didn't have to carry that between tools."** Bounded cross-tool handoffs (e.g., running authorized checks and drafting an issue update without posting) with explicit plan approval and plain reporting of what succeeded, what failed, and what was left undone.

**MVP Scope Decision:** Per [butler-your-work-one-step-ahead.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-your-work-one-step-ahead.md) and [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md), **cross-tool execution (Gen 3) is the direction, not an MVP promise.** The MVP delivers **Gen 1 + the empirical foundation of Gen 2** inside a local VS Code extension, establishing the interaction, safety, and personalization contract before expanding across tools (macOS + Chrome).

---

## 2. Primary MVP Goals

### Goal 1: Prove Immediate, Zero-Setup Navigation Value (Gen 1 — `Open related test`)
- **What it delivers:** When a developer explicitly saves an eligible source file (`.ts` or `.tsx` under `src/`, excluding declaration and test files), Butler checks deterministic repository layout conventions (`tests/<dir>/<name>.test.ts(x)` and `src/<dir>/<name>.test.ts(x)`).
- **Why it matters:** Butler must be useful on day one without history, onboarding conversations, or user profiles. If normal editor shortcuts (`Cmd+P` / quick open) are already just as good, Butler has not earned screen space.
- **Strict abstention:** Abstain on 0 hits, on 2+ distinct canonical targets (never guess), or on inconclusive filesystem/I/O errors.

### Goal 2: Validate Local Habit Recognition Without Creepiness (Gen 2 — `Open usual next file`)
- **What it delivers:** An opt-in, empirical frequency rule (not an LLM or process-mining system) that tracks eligible post-save editor transitions within a 30-second window inside the same workspace root.
- **Pilot thresholds (to validate, not final claims):**
  - Window: latest 10 eligible transitions within the last 14 calendar days.
  - Qualification: at least **4 observations**, at least **3 for the same destination** across at least **2 calendar days**, and **>= 75% share** (e.g., `3 of 4` across 2 days qualifies; `3 of 5` does not).
  - Priority: If both `Open related test` and `Open usual next file` qualify, show `Open related test` once (if both point to the same file, show once with the test reason).
- **Why it matters:** Tests what differentiates Butler from static editor shortcuts—recognizing workflows where no naming convention connects files (e.g., code file -> release checklist).

### Goal 3: Enforce the Quiet "Reveal, Then Decide" UX Contract
Across all MVP workflows, Butler separates **"there's something here"** from **"here's what would happen"**:
- **Zero flow interruption:** Editing, typing, composing text, and Auto Save (`AfterDelay` / `FocusOut`) never trigger cues, popups, or learning samples. No focus theft, no ghost text competing for `Tab`, no toast on passive invalidation.
- **One candidate, two steps:**
  1. **Reveal:** Show at most one passive, file-scoped status chip (`Butler · 1`) on explicit save, or invoke `Butler: Show Suggestion` (`butler.showSuggestion`) via Command Palette.
  2. **Decide:** Opening the preview shows one native Quick Pick naming **one action**, **one destination path**, and **one checkable reason** (never a persuasive "AI thinks this will help" claim).
- **Three distinct outcomes:**
  - **Open (`Open test file` / `Open usual next file`):** Performs the single allowed MVP effect (`openExistingFile`) after revalidation.
  - **Dismiss (`Dismiss suggestion`):** Suppresses the current candidate for the current document version only.
  - **Cancel (`Escape` / hide):** Closes the preview without dismissing the suggestion, changing state, or recording negative preference feedback.

### Goal 4: Maintain Strict Authority, Security, and Privacy Boundaries
- **Runtime boundary (MVP):** Trusted, local desktop workspaces only. Disabled in Restricted Mode, remote sessions, web/virtual workspaces, and empty windows.
- **Action boundary (MVP):** Recommender proposes; a separate `ActionRunner` is the *only* component allowed to open an editor (`openExistingFile`). No shell execution, task running, file writes, clipboard access, cloud inference, accounts, or background repo scans.
- **Path containment:** Reject absolute paths, traversal segments, external URIs, symlinks escaping the workspace root, directories, and non-regular files via canonical path-component containment checks.
- **Learning & privacy boundary:**
  - Learning is **default off** via a user-scoped opt-in that repository settings cannot override.
  - Separate `butler.enabled` kill switch immediately cancels work, clears candidates, and hides UI.
  - No self-training: Butler-driven navigation, preview opens, cancellations, and dismissals never count as training samples.
  - Never read or log source text, keystrokes, terminal output, clipboard, credentials, or Git history. Relative paths stay strictly in local `workspaceState` partitioned by root identity and are omitted from logs and metrics.
  - Turning off learning immediately invalidates in-memory history and schedules deletion via a non-synced local **consent generation** marker (missing consent marker fails closed).

---

## 3. Explicit Non-Goals for the MVP

Per [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md) and [butler-inline-suggestions-without-breaking-flow-v2.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md), the MVP explicitly excludes:
- Floating cross-app assistant widgets, voice interfaces, or broad telemetry backends.
- CodeLens, gutter markers, review queues, and `Butler: Inspect Selection` (held out of the initial baseline release or tested only behind isolated formative switches after the chip + Command Palette baseline works).
- Multi-step routines, running targeted tests, file mutations/diffs, PR or ticket posting, code sharing, cross-device profile sync, and cloud LLM calls.

---

## 4. Success Criteria & Pilot Validation Plan

### Engineering & Release Gates
1. **Latency targets (to measure, not promise):**
   - `p95 < 250 ms` from `didSave` to status chip on supported local fixtures.
   - `p95 < 150 ms` from user activation to visible Quick Pick for a ready candidate.
   - Bounded async evaluation: `5 s` max pairing age (`willSave` -> `didSave`), `750 ms` evaluation deadline, `2 min` candidate expiry.
2. **Correctness & race-safety gates:**
   - Stale generation `N` never overwrites `N+1`.
   - Double-acceptance yields at most one `showTextDocument` call.
   - Deleted/escaped/stale targets fail safely with a non-modal message only on explicit user action (never on passive expiry).
3. **Accessibility gates:** Full keyboard parity, high-contrast theme verification, and real screen-reader QA capturing announcements for chip, target, reason, dismissal, and errors.

### Pilot Questions & Hold Criteria
The pilot must answer three empirical questions ([butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md)):
1. **Does Butler save a navigation step?** Counterbalanced tasks comparing Butler vs normal VS Code navigation, measuring time to correct target and mistaken opens (separate unaided chip discovery from command usage). Formative benchmark from [butler-inline-suggestions-without-breaking-flow-v2.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md): **>= 6 of 8** participants discover and correctly interpret the cue without mistaking it for a diagnostic.
2. **Does the local profile add value?** Path-free local counts (`eligible`, `shown`, `preview_opened`, `dismissed`, `opened_target`, `expired`) using separate denominators for eligible opportunities vs shown cues, plus qualitative review with opted-in pilot users on whether learned suggestions matched actual intent.
3. **Does the experience stay quiet?** **Hold the pilot immediately** for any unsolicited popup, wrong-destination open, cross-root escape, focus theft, or profile write before opt-in.

### The 10.0/5.0 Bar
Success is not demo surprise—it is **switching Butler off and feeling the extra manual context-carrying return**: first missing the right file being ready (Gen 1), then missing personal routines appearing unprompted (Gen 2), and eventually missing end-to-end cross-tool handoffs (Gen 3).
