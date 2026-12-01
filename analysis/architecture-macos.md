---
title: "Architecture — Butler macOS Application"
source_docs:
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-your-work-one-step-ahead.md"
  - "../docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md"
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
note: "Adapts the modular architecture, state machine, data contracts, and authority boundaries specified for VS Code in docs/processed to a native macOS host application."
---

# Architecture — Butler macOS Application

## 1. Architectural Goal & Design Philosophy

The Butler macOS application acts as the **local desktop coordinator, rule/learning engine, and bounded action broker** across a user's local workspaces and connected tool adapters (such as Chrome via `butler-bridge` and VS Code).

Per [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md), the architecture enforces a strict rule: **the recommender only proposes; a separate, isolated Action Runner is the only component permitted to execute a validated effect.** All core state, policy, and learning logic lives in a pure, host-agnostic module (`ButlerCore`) testable with an injected clock and fake filesystem without launching UI.

---

## 2. High-Level Component Diagram

```text
  macOS App / Focus Events        Chrome Extension (via butler-bridge)
             │                                     │
             ▼                                     ▼
  ┌──────────────────┐                  ┌─────────────────────┐
  │  MacHostAdapter  │                  │  BridgeServerActor  │
  └────────┬─────────┘                  └──────────┬──────────┘
           │         SourceSnapshot / Events       │
           └───────────────────┬───────────────────┘
                               ▼
                 ┌───────────────────────────┐
                 │  Controller / StateMachine│◄──── User activates chip / hotkey
                 │   (idle/eval/avail/prev)  │
                 └──────┬─────────────┬──────┘
                        │             │
            ┌───────────▼──┐       ┌──▼───────────────┐
            │CandidatePolicy│       │  PreviewPanel UI │ (Non-stealing NSPanel
            │(Priority/Sup.)│       │  & MenuBar Chip  │  + NSStatusItem)
            └──────┬───────┘       └──┬───────────────┘
                   │                  │ Typed PreviewChoice
         ┌─────────┴─────────┐        │ ('open' | 'dismiss' | 'cancel')
         ▼                   ▼        ▼
  ┌──────────────┐   ┌──────────────┐ │
  │Deterministic │   │  UsualNext   │ │
  │  Rules       │   │  Rule        │ │
  └──────┬───────┘   └──────▲───────┘ │
         │                  │         │
         │           ┌──────┴───────┐ │
         │           │Opt-In Learner│ │
         │           │& Local Store │ │
         │           └──────▲───────┘ │
         │                  │         │
         └──────────┬───────┴─────────┴──────┐
                    ▼                        ▼
           ┌─────────────────┐      ┌──────────────────┐
           │ SafeValidator   │─────►│   ActionRunner   │
           │ (Path/URL/State)│      │(Bounded Effects) │
           └─────────────────┘      └──────────────────┘
```

---

## 3. Module Ownership & Boundaries

Mirroring the ownership table in [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):

| Module | Owns | Explicitly Does NOT Own |
|---|---|---|
| **`AppDelegate` / `MacHostAdapter`** | `NSApplication` lifecycle (`LSUIElement`), `NSWorkspace` frontmost-app observation, global shortcut registration, configuration/kill-switch sync, disposal. | Rule evaluation, persistence writes, or opening targets directly. |
| **`ButlerCore/Controller` & `Policy`** | Single current `SourceSnapshot` & `Candidate`, monotonic `generation` counter, 750 ms evaluation deadline, 2-minute expiry timer, priority, per-version suppression, action dispatch. | AppKit UI rendering, raw filesystem traversal, or bridge socket I/O. |
| **`ButlerCore/Rules`** | Deterministic cross-context rules (e.g., workspace/repo -> related test/doc/PR) and `UsualNext` empirical frequency rule; unit-testable with fake clock/inputs. | UI rendering, store mutations, or side effects. |
| **`ButlerLearning/Sampler` & `Store`** | Eligible transition sampling (30 s window), bounded per-root profile (100 source buckets, 10 `{ target, day }` records, 14-day retention), schema validation, consent generation & deletion. | Inferring intent from UI clicks/dismissals or reading file/page contents. |
| **`MacHost/SafeValidator` & `ActionRunner`** | Canonical filesystem path containment (rejecting traversal, external symlinks, non-regular files), URL scheme/origin allowlists, pre/post-await snapshot rechecks, single bounded execution path. | Candidate generation, ranking, or silent retries on failure. |
| **`MacUI/StatusChip` & `PreviewPanel`** | `NSStatusItem` (`Butler · 1` when active, hidden at 0), keyboard-accessible `NSPanel` preview (action, destination, verifiable reason), focus restoration on `Escape`. | Ranking, learning, or autonomous execution. |
| **`Bridge/BridgeServerActor`** | Unix domain socket listener (`bridge.sock`), framing, connection lifecycle, relaying Chrome `SourceSnapshot`s and returning `Candidate` / `ActionResult` envelopes. | Bypassing `Controller` or `SafeValidator`. |

---

## 4. Core State Machine & Timing Contracts

The macOS `Controller` implements the exact 5-state machine from [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):

- **`idle` -> `evaluating`:** Triggered by an eligible context transition (e.g., explicit IDE save relayed locally, or eligible Chrome/app transition). Captures `SourceSnapshot` and increments monotonic `generation`.
- **`evaluating` -> `available`:** Bounded by a **750 ms evaluation deadline** (pilot default). If a candidate wins priority and `generation` still matches active context, publishes `Candidate` (with **2-minute expiry**) and reveals `Butler · 1` in the menu bar without stealing focus. Otherwise returns to `idle`.
- **`available` -> `previewing`:** Triggered by clicking the `NSStatusItem` or pressing the show-suggestion command/hotkey. Opens one `PreviewPanel` bound to `candidate.id` (never stacking a second panel).
- **`previewing` -> `available` / `idle` on `Escape`:** Closes panel, restores focus to the prior app/window, and leaves the candidate recoverable until expiry—**zero dismissal or negative learning signal**.
- **`previewing` -> `idle` on `Dismiss`:** Suppresses `(sourceKey, version)` in memory and hides chip.
- **`previewing` -> `validating` on `Open`:** Latches acceptance synchronously, freezes any active learning sampler, revalidates snapshot/target/window state, consumes candidate, and dispatches `ActionRunner`. Stale or failed actions never substitute another target.
- **Any non-idle state -> `idle`:** Context edit, app/tab switch, candidate expiry, or `butler.enabled = false` immediately increments `generation` and clears only the affected candidate/preview. No toast is ever shown on passive invalidation.

---

## 5. MacOS UI Surface Contract (Quiet & Accessible)

- **Menu Bar Chip (`NSStatusItem`):**
  - Displays text (`Butler · 1`) rather than color/icon alone; sets VoiceOver accessibility label (`"Butler, 1 suggestion for the active context"`).
  - Never animates, bounces, or uses warning/error badges.
- **Preview Surface (`NSPanel` / SwiftUI Popover):**
  - Non-activating when passive; becomes key *only* when explicitly invoked by click or shortcut, and returns focus cleanly on `Escape`.
  - Displays:
    1. **Action verb + target name** (e.g., `Open related test · tests/checkout/totals.test.ts` or `Focus PR tab · github.com/...`).
    2. **Checkable reason** (e.g., `"Matches this source file by test naming convention"` or `"After saving this file, this was your next target in 3 of 4 recent observations"`).
    3. **Explicit actions** (`Open ...`, `Dismiss suggestion`) navigable via `↑`/`↓` and `Enter`.
  - Error feedback (e.g., `"Butler couldn't open the target because it's no longer available"`) appears as a non-modal status message *only* if the user explicitly tried to act on a vanished/stale target.

---

## 6. Security, Privacy & Persistence Boundaries

1. **Separated State:** Observed transitions, user-taught routines (Gen 2), and authorized action scopes (Gen 3) are stored in separate, explicitly typed schemas.
2. **Safe File & URL Validation (`SafeValidator`):**
   - For local files: reject relative traversal (`..`), unsupported URI schemes, and symlinks resolving outside the registered workspace root (`realpath` component-wise prefix check). Verify regular file status before and after async checks.
   - For cross-tool URLs/tabs (Chrome): allow only `https:` (or explicitly allowlisted `http://localhost` dev fixtures), never `javascript:`, `file:`, or `data:` URLs.
3. **Consent Generation & Fail-Closed Deletion:**
   - Profile store checks `consentGeneration` on load and before every write.
   - Disabling learning immediately drops the in-memory store, increments/clears the non-synced consent marker, and deletes stored profiles on the serialized store actor. Missing marker -> fail closed to empty.
4. **Zero Content Exfiltration:** Store records hold only `{ targetKey, localCalendarDay }`. Logs and local pilot counters omit file paths, URLs, titles, and source text.
