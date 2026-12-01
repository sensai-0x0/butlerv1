---
title: "Task List — Butler UI/UX & Interaction Configuration"
source: "./butler-uiux.md"
applies_to:
  - "core/macos/ (primary: menu bar, panels, Accessibility)"
  - "core/chrome/workflow-mirror/ (popup, presence cursor)"
  - "shared/ (tokens, context schema, copy)"
status: "Draft"
---

# Butler UI/UX Task List

Step-by-step build instructions for the interaction model and UI described in [butler-uiux.md](./butler-uiux.md). Tasks use the repo's `x.0` parent / `x.y` child numbering. Each child task lists **Steps** (what to configure, in order) and **Done when** (the check that closes it).

The guiding rule for every task: Butler is a small, trusted layer above the Mac. It disappears when unused, explains itself when it appears, and leaves the user in control of what it sees and changes.

---

## 0.0 Decisions to settle first

The spec and what is already built disagree in five places. Settle these before starting 1.0, because they change tokens, copy, and state names everywhere.

| # | Topic | Spec says | Built today | Recommendation |
|---|---|---|---|---|
| D1 | State names | Dormant → Aware → Offering → Working | Chrome popup: Listening / Building | Adopt the spec's four states as the shared model (1.0). Keep "Listening" and "Building" as user-facing labels: Listening covers Dormant and Aware, Building is a kind of Working (recording a routine). |
| D2 | Accent colour | "Butler brand blue", system colours otherwise | Enso green from the logo (`#4A6656`), seal red for recording | Use enso green as the brand accent, since it comes from the logo. Use system green/orange/red for success, warning and danger. Recording keeps its own token so it never reads as "danger". |
| D3 | Typeface | System font (SF Pro), no decorative type | Chrome popup uses Schibsted Grotesk | Switch the popup to the system stack (`-apple-system, BlinkMacSystemFont, system-ui`) so Chrome and macOS match. |
| D4 | Motion | Fixed durations: 120 / 160 / 200 ms, ease-out | Springs throughout | Use the spec's duration tokens for every appear, open and apply. Only continuous pointer-following (the Chrome cursor) keeps a spring. |
| D5 | Selection trigger | Selecting text shows a chip | Chrome rules forbid acting on drag-select | On macOS, show the chip only after the selection settles (mouse-up plus 300 ms with no change), never mid-drag, and never take focus. In Chrome, keep selection explicit (context menu or shortcut). |

**Status (2026-12-02):** all five recommendations accepted as written and implemented on `feat/uiux-phases`. Two implementation constraints from the repo guardrails refine them:

- **No global event monitors.** "Settled" (D5) means no further `kAXSelectedTextChangedNotification` for 300 ms, and "click outside" (3.6) is detected from Accessibility focus changes and app activation, not `NSEvent.addGlobalMonitorForEvents`.
- **No prompting API.** Onboarding (5.1) checks `AXIsProcessTrusted()` and opens System Settings directly; `AXIsProcessTrustedWithOptions` and `AXUIElementCreateSystemWide` stay forbidden by `macos-guard.py`.

**Open:** recording the Accessibility selection-assistant exception in `.agents/rules/macos.md` and `core/macos/AGENTS.md` needs the owner's sign-off.

**Done when:** each decision is recorded (accepted or changed) at the top of this file and in `core/macos/AGENTS.md` / `core/chrome/AGENTS.md`.

---

## 1.0 Shared foundations (`shared/`)

### 1.1 Design tokens as one source of truth
**Steps**
1. Create `shared/design/tokens.json` with the spec's values:
   - Spacing: `4, 8, 12, 16, 24`.
   - Radius: `sm 6, md 10, lg 14`.
   - Type: `title 15 semibold`, `body 13 regular`, `caption 11 regular`, `mono 12 regular`.
   - Motion: `fast 120`, `base 160`, `panel 200`, easing `easeOut`.
   - Elevation 1–3, as described in the spec's layout table.
2. Add colour roles: `accent`, `surface`, `textPrimary`, `textSecondary`, `success`, `warning`, `danger`, `focus`, `record`. Give each a light and a dark value. System-backed roles name the system colour (`systemGreen`, `labelColor`, …); brand roles (`accent`, `record`) carry hex values per D2.
3. Add a small generator script (`shared/design/build_tokens.py`) that writes:
   - `core/macos/Sources/ButlerMacHost/UI/DesignTokens.swift` (an enum with static constants; `NSColor(named:)` or system colours).
   - `core/chrome/workflow-mirror/src/ui/tokens.generated.css` (CSS variables) and `tokens.generated.ts`.
4. Replace the hand-written values in `src/ui/tokens.ts` and `popup/style.css` with imports of the generated files.

**Done when:** changing one value in `tokens.json` and re-running the script updates both apps. CI fails if the generated files are stale.

### 1.2 Context object schema
**Steps**
1. Add `shared/schemas/ContextObject.schema.json` (Draft 2020-12) matching the spec's example:
   - `app`, `surface`.
   - `text_block`: `id`, `role`, `content_scope` (`selection | field | document`), `text`, `caret`, `selection`.
   - `ui_context`: `window_title`, `visible_elements`, `likely_task`.
   - `confidence` (0–1).
   - `privacy`: `redacted_fields`, `retention` (`session_only | task_only`).
2. Mark `text` optional. It is filled only for an explicit selection or an approved field, never for whole windows.
3. Mirror the schema in Swift (`ButlerCore/Contracts/ContextObject.swift`) and Zod (`src/contracts/context.ts`). Add round-trip tests on both sides.

**Done when:** `butler-contracts` validates the new schema, and both mirrors pass valid and invalid fixtures.

### 1.3 Copy system
**Steps**
1. Create `shared/copy/strings.json` keyed by situation, using the spec's "good copy" column as the source text:
   - `context.detected`, `suggestion.*`, `apply.confirm`, `uncertain`, `permission.accessibility`, `permission.events`, `failure.*`, `privacy.*`.
2. Encode the copy rules as a lint script (`shared/copy/lint_copy.py`). It fails if any string:
   - contains "just", "simply", or "automatically" next to an action verb;
   - uses "I " as the subject (Butler is not anthropomorphic);
   - is a generic error such as "Something went wrong".
3. Generate `Localizable.strings` for macOS and a TS module for Chrome from the same file.

**Done when:** both apps read every user-facing string from the generated files, and the copy lint runs in CI.

---

## 2.0 Interaction state machine

### 2.1 Define the four states and their triggers
**Steps**
1. In `ButlerCore`, add `InteractionState` with the cases `dormant`, `aware(ContextObject)`, `offering(Candidate)` and `working(Session)`. Keep it separate from the existing 5-state candidate `Controller`. `offering` wraps a controller candidate; it does not replace the controller.
2. Implement transitions as a pure reducer (`reduce(state, event) -> state`), using this table:

| From | Event | To | Condition |
|---|---|---|---|
| dormant | supported context detected | aware | app enabled, Butler not paused |
| aware | meaningful trigger | offering | settled selection, a draft over 40 words, a repeated routine, or the hotkey; confidence ≥ 0.60 |
| aware | typing only | aware | never promote on typing alone |
| offering | user opens chip / presses hotkey | working | — |
| offering | Escape, click outside, context change, expiry | aware | no dismissal penalty for Escape |
| offering | Dismiss | aware | suppress this context version |
| working | Apply / Discard / Close | aware | always offer Undo after Apply |
| any | pause, permission revoked, sensitive content | dormant | clear chips and cards immediately |

3. Gate `aware → offering` by confidence (see 4.3). Below 0.60, stay in `aware`; Butler is then reachable only from the menu bar or the hotkey.
4. Mirror the reducer in TypeScript for Chrome. Listening corresponds to `dormant`/`aware`, and Building to `working`.

**Done when:** table-driven unit tests cover every row on both platforms, including "typing never promotes".

### 2.2 Global hotkey
**Steps**
1. Change the default in `CarbonHotkeyManager` from ⌘⇧B to ⌥Space, as the spec requires.
2. On registration failure (another app owns ⌥Space), fall back to ⌘⇧B and say which shortcut is active in the menu-bar menu.
3. Add a shortcut recorder in Settings. Store the chosen shortcut in user defaults, never in synced storage.

**Done when:** the hotkey opens the command palette (6.2) from any app, and the menu bar shows the active shortcut.

---

## 3.0 macOS window model and layers

All Butler surfaces are `NSPanel`s, not regular windows. `NonStealingCapturePanel` in `ButlerAppDelegate.swift` is the starting point; split it into one class per layer.

### 3.1 Menu-bar controller
**Steps**
1. Keep `LSUIElement = YES` (no Dock icon).
2. Use the enso template image for the status item. Pick its variant by privacy state (5.4): normal, paused (hollow), or cloud processing (with a dot).
3. Build the menu in this order:
   - Status line ("Local only", "Paused", …).
   - Open Butler (shows the active shortcut).
   - Pause / Resume.
   - What Butler can see now…
   - Settings…
   - Quit.

**Done when:** every item is reachable by keyboard and VoiceOver reads the status line.

### 3.2 Context chip panel
**Steps**
1. Create `ContextChipPanel: NSPanel` with:
   - `styleMask: [.nonactivatingPanel, .borderless]`;
   - `level = .statusBar`;
   - `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]`;
   - `hidesOnDeactivate = false`, `isOpaque = false`, `backgroundColor = .clear`.
2. Override `canBecomeKey` and `canBecomeMain` to return `false`. The chip never takes focus.
3. Use an `NSVisualEffectView` with `.popover` material, `radius-sm` corners, and elevation-1 (subtle shadow plus a 1 px hairline).
4. Size it 28–32 pt high and at most 220 pt wide, truncating with an ellipsis.
5. Anchor it to the AX bounds of the selection or field (4.1):
   - Place it 8 pt above the selection's end.
   - Flip below when there is no room.
   - Never overlap the selection rectangle.
   - Clamp it to the visible frame of the screen.
6. Enforce one chip per active context. Showing a new chip closes the old one.

**Done when:** selecting text in Notes, Mail and TextEdit shows one chip that never covers the selection, and typing continues uninterrupted while it is visible.

### 3.3 Context card panel
**Steps**
1. Create `ContextCardPanel` with `[.nonactivatingPanel, .borderless]`. `canBecomeKey` returns `true`, but the panel becomes key only when the user explicitly opens it.
2. Width 280–360 pt, `radius-md`, elevation-2, 12 pt padding.
3. Lay out the content in this order:
   - Context label ("Selected text").
   - Quoted excerpt (at most 2 lines).
   - Recommendation.
   - Primary action.
   - Secondary actions.
   - Caption line with source and confidence.
4. Reposition it on screen-edge collisions, using the same rule as the chip: never cover the text being edited.
5. Keyboard: Tab and Shift-Tab cycle the actions, Return triggers the primary action, and Escape closes the card and restores focus to the host app (call `NSRunningApplication.activate` on the previously frontmost app).

**Done when:** a keyboard-only user can open, act on and dismiss the card, and focus returns to the exact field they were in.

### 3.4 Butler panel
**Steps**
1. Create `ButlerPanel` with `[.nonactivatingPanel, .titled, .resizable, .fullSizeContentView]`. It is 360 pt wide by default, 480 pt at most, with `radius-lg`.
2. Support three placements, remembered per user:
   - Docked to the right edge.
   - Floating beside the active window.
   - Centred command palette.
3. Build three regions: **Context** (what Butler sees), **Conversation/Actions**, and **Results**.
4. Move the existing `ButlerConsoleView` tabs (874 lines) into this panel and split them into one view per region. Keep files under 400 lines.

**Done when:** the panel opens with the hotkey, keeps the host app frontmost unless the user clicks into the panel, and closes with Escape or the hotkey.

### 3.5 Confirmation layer
**Steps**
1. Use a sheet attached to the Butler panel. When there is no panel, use a centred panel with a dimmed backdrop (elevation-3).
2. Show:
   - The exact effect ("Replace selected text with the suggested revision?").
   - The scope.
   - A before/after preview.
   - Confirm and Cancel. Cancel is the default button for destructive actions.
3. Block accidental confirmation: ignore Return for the first 300 ms after the sheet appears.

**Done when:** every action that changes external state goes through this layer. A test asserts the action runner refuses to run without a confirmation token.

### 3.6 Layer focus and dismissal rules
**Steps**
1. Centralise the spec's layer table in a `LayerCoordinator`:

| Layer | Focus | Dismissal |
|---|---|---|
| Chip | never | auto-hide, Escape, click outside |
| Card | only when opened | Escape, click outside, context change |
| Panel | when opened intentionally | Escape, close button, hotkey |
| Confirmation | yes, blocks | explicit Confirm / Cancel |

2. Detect "click outside" from `kAXFocusedUIElementChangedNotification` and `NSWorkspace.didActivateApplicationNotification`: any focus or app change dismisses the chip and card. Global event monitors are forbidden by `macos-guard.py`.

**Done when:** UI tests cover each dismissal path for each layer.

---

## 4.0 Screen understanding (Accessibility pipeline)

### 4.1 Read the active surface through Accessibility
**Steps**
1. Add an `AccessibilityReader` actor in `ButlerMacHost` with a `ContextReaderPort` protocol in `ButlerCore`, so the core stays free of AppKit.
2. Observe `NSWorkspace.didActivateApplicationNotification` for the focused app. Use `AXObserver` for `kAXFocusedUIElementChangedNotification` and `kAXSelectedTextChangedNotification` on that app only.
3. On a settled selection (300 ms with no further selection-change notification, per D5), read `kAXSelectedTextAttribute`, `kAXSelectedTextRangeAttribute` and the bounds via `kAXBoundsForRangeParameterizedAttribute`.
4. Read the window title and the roles of visible top-level elements only. Never walk the whole AX tree, and never read text outside the selection or focused field.
5. Do all AX calls off the main thread with a 100 ms timeout per call. If a read fails, return nothing rather than retrying.

**Done when:** selecting text in five common apps produces a valid `ContextObject`, and Instruments shows no main-thread AX calls.

### 4.2 Context hierarchy
**Steps**
1. Build the `ContextObject` in the spec's priority order, stopping as soon as a level determines the task:
   1. Explicit intent.
   2. Active surface.
   3. Content semantics.
   4. Task pattern.
   5. Environmental constraints.
2. Fill `likely_task` only from levels 1–4. Level 5 can only lower confidence or block, never raise.

**Done when:** unit tests show explicit intent always overriding inferred task patterns.

### 4.3 Confidence gating
**Steps**
1. Compute `confidence` from simple named signals (a supported app, an editable role, a selection present, a known task pattern). Each signal has a documented weight. Do not use a model call to score confidence.
2. Apply the spec's bands:
   - 0.85 and above: show the suggested action directly in the chip.
   - 0.60–0.84: show the neutral chip, "Butler can help with this selection".
   - Below 0.60: no proactive surface.
3. Show the rationale ("Selected text in Mail") in the card's caption line whenever the action modifies content.

**Done when:** fixture contexts at 0.59, 0.60, 0.84 and 0.85 produce no chip, a neutral chip, a neutral chip, and an action chip respectively.

### 4.4 Sensitive content
**Steps**
1. Treat these as sensitive:
   - Any `AXSecureTextField`.
   - Fields whose role description or identifier mentions password, card, CVV, SSN, or one-time code.
   - Password-manager apps (a bundle-ID denylist).
2. When content is sensitive:
   - Set `privacy.redacted_fields`.
   - Drop `text`.
   - Suppress previews.
   - Switch the privacy status to "Sensitive content".
   - Require explicit permission before any processing.
3. Never log or persist sensitive field values, even in debug builds.

**Done when:** tests prove a secure field never yields text, and the status changes to "Sensitive content".

---

## 5.0 Permission and privacy UX

### 5.1 Accessibility onboarding sequence
**Steps**
1. Before opening System Settings, show an explanation screen in the Butler panel with the spec's copy:
   > Butler needs Accessibility access to understand the app you're using. It can read the active window's structure and text context to offer relevant help. Butler does not need this permission to use its own notes, settings, or manually pasted text.
2. Offer exactly two buttons: "Open Privacy & Security" (opens `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`; the prompting `AXIsProcessTrustedWithOptions` API is not used) and "Not now".
3. Poll `AXIsProcessTrusted()` every second while the screen is visible. Advance automatically once access is granted.
4. On "Not now", stay fully usable for pasted text and notes, and show a "Restricted" state (6.4) wherever screen context would have been used.

**Done when:** a fresh user can complete onboarding without leaving Butler confused, and revoking access in System Settings returns Butler to the Restricted state within 2 seconds.

### 5.2 Event-control permission (later, Phase 3)
**Steps**
1. Ask only when the user first chooses an action that operates another app, using the spec's copy ("Butler needs permission to interact with apps on your behalf…").
2. Never request it during onboarding.

**Done when:** a fresh install with only Phase 1–2 features never shows this request.

### 5.3 "What Butler can see now"
**Steps**
1. Add a live view, reachable from the menu bar, that lists:
   - The focused app.
   - Whether that app is enabled.
   - The current scope (none, selection, field).
   - The processing destination.
   - Retention.
2. Each row has an inline control: enable or disable this app, pause Butler, or forget this session.

**Done when:** each control takes effect immediately and the view updates live.

### 5.4 Persistent privacy status
**Steps**
1. Implement five states: Local only, Cloud processing, Paused, Session-only, and Sensitive content.
2. Show the state in three places:
   - The menu-bar icon variant (3.1).
   - The menu status line.
   - The caption line of every card.
3. Cloud processing must say what leaves the device ("Selected text will be sent to {provider}") before sending, not after.
4. In Chrome, show the same states in the popup footer (`SyncNote`) using the shared copy.

**Done when:** no code path sends content off-device while the status says "Local only". Add a test on the LLM client port.

### 5.5 Per-app controls
**Steps**
1. Add an app allowlist in Settings. Apps start disabled, except a starter set offered during onboarding (Notes, Mail, TextEdit, Pages), mirroring Chrome's starter sites.
2. Add a "Don't help in {App}" item to the chip's context menu.

**Done when:** a disabled app never produces an `aware` state.

---

## 6.0 Interaction patterns

### 6.1 Selection-first (Phase 1)
**Steps**
1. Selection settles (D5), then the reducer goes `aware → offering` and shows the chip (3.2) with a 120 ms fade and a 4 pt upward shift.
2. The chip opens on click, on hover after 600 ms, or with ⌥Space. The card then shows three actions: **Explain**, **Improve**, **Extract**.
3. Improve and Extract show a before/after preview (8.1) and an explicit Apply. Explain is read-only.
4. Apply replaces only the original selection range. Re-read the selection first; if it changed, abort with "Butler couldn't apply this because the selection changed."
5. After applying, highlight the changed range for 160 ms, then show "Replaced selection" with Undo for 8 seconds.
6. Process locally only in Phase 1. If no local model is available, show the Restricted state rather than falling back to the cloud.

**Done when:** the full flow works keyboard-only in Mail and Notes, and Undo restores the original text exactly.

### 6.2 Command-first
**Steps**
1. ⌥Space opens the Butler panel in palette placement, with a single text field focused.
2. On submit, show the interpreted plan: the steps, the affected scope ("the visible article", "a new note in Notes"), and the destination.
3. Require confirmation (3.5) for anything that changes external state. Read-only plans may run immediately.

**Done when:** the spec's example ("Summarize the open article into five bullets and save it to Notes") shows the plan and asks "Continue?" before writing.

### 6.3 Ambient-first routines (Phase 3)
**Steps**
1. Offer a routine only after the user has completed it manually at least once (in Chrome, a saved recording from Building mode counts).
2. Present it as a chip suggestion, never as an automatic run.
3. The routine editor lets the user name, edit, schedule and delete it, and shows exactly which apps, fields and actions it will touch.
4. Require confirmation on the first run and whenever the scope changes. Store a scope hash so any change is detected.

**Done when:** editing a routine to add an app forces re-confirmation on its next run.

### 6.4 Progress and result states
**Steps**
1. Implement one `ResultState` enum shared by card and panel: `thinking`, `ready`, `applied`, `needsInput`, `failed`, `restricted`.
2. Render each as follows:
   - **Thinking:** an inline indeterminate indicator for under 1 s, then determinate progress. Never block the screen.
   - **Ready:** a preview with Apply and Discard.
   - **Applied:** a brief confirmation with Undo.
   - **Needs input:** one specific question.
   - **Failed:** a plain reason, Retry, and a manual alternative.
   - **Restricted:** the limitation and a path to enable it.
3. Write failure copy from the copy system (1.3), for example "Butler couldn't read this field. Try selecting the text instead."

**Done when:** every state has a snapshot test in light, dark and increased-contrast appearances.

---

## 7.0 Motion and feedback

### 7.1 Apply motion tokens
**Steps**
1. Use these motions:
   - Chip appears: 120 ms fade plus 4 pt upward shift.
   - Card opens: 160 ms scale from 0.98 to 1.0.
   - Panel opens: 200 ms slide and fade.
   - Applied change: 160 ms highlight, then fade.
   - Errors: no shake.
2. On macOS, use `NSAnimationContext` with `timingFunction = .easeOut` and durations from `DesignTokens`.
3. In Chrome, replace the popup springs with duration tokens (D4); only the cursor follow keeps its spring.

**Done when:** a grep finds no hard-coded animation durations outside the token files.

### 7.2 Reduce Motion and Reduce Transparency
**Steps**
1. Read `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` and `…ShouldReduceTransparency`, and observe their change notification.
2. With Reduce Motion on, replace all movement with an instant opacity change. With Reduce Transparency on, swap visual-effect materials for solid `surface` colours.
3. Chrome already honours `prefers-reduced-motion`. Add `prefers-reduced-transparency` where a translucent surface is used.

**Done when:** with both settings on, every state is still fully understandable from static screenshots.

---

## 8.0 Content preview and undo

### 8.1 Before/after preview
**Steps**
1. Show a word-level diff of the selection. Deletions are struck through, insertions underlined; colour is never the only signal (D2).
2. Cap the preview at 6 lines, with "Show full change" expanding it in the panel.

**Done when:** a VoiceOver user hears "Removed: … Added: …" for each change.

### 8.2 Undo
**Steps**
1. Before applying, snapshot the original text and range. Undo restores both exactly.
2. Also register the change with the host app's undo manager when it is reachable through AX; otherwise rely on Butler's own Undo.
3. Keep the Undo affordance for 8 seconds in the chip, and for the session in panel history.

**Done when:** Undo works both after the chip disappears (from history) and when the host app's ⌘Z is used.

---

## 9.0 Accessibility

### 9.1 VoiceOver
**Steps**
1. Give every control an accessibility label naming the action and the scope ("Improve wording of selected text").
2. The chip is an accessibility element with role `button` and a help string giving its shortcut.
3. Announce context changes with `NSAccessibility.post(element:notification: .announcementRequested)` at `.medium` priority, and never while the user is typing in the host field: defer until 1 s after the last keystroke.

**Done when:** a VoiceOver walkthrough of 6.1 completes without sight, and announcements never interrupt typing.

### 9.2 Keyboard, targets, contrast
**Steps**
1. Every action is reachable by keyboard, with a logical tab order and visible focus rings in the system accent colour.
2. Text is at least 13 pt (11 pt for captions only). Controls are at least 28 × 28 pt on macOS and 24 × 24 CSS px in Chrome.
3. Check contrast for every token pair in light, dark and increased contrast. Body text needs 4.5:1, large text and icons 3:1.

**Done when:** automated contrast checks over `tokens.json` pass, and `axe-core` passes on the Chrome popup.

---

## 10.0 Chrome surface alignment (`core/chrome/workflow-mirror/`)

### 10.1 Bring the popup onto the shared system
**Steps**
1. Import the generated tokens (1.1) and strings (1.3). Switch the typeface per D3.
2. Map the popup onto the shared states (2.1): the mode dial stays the user control; the footer shows the privacy status (5.4).
3. Keep the Chrome-specific rules: no auto-open on selection, presence cursor only on granted sites, badge as the passive cue.

**Done when:** the popup e2e suite passes and screenshots match the macOS card in type, spacing and colour roles.

### 10.2 Offering in Chrome
**Steps**
1. When the bridge sends `candidate_offer`, show the badge `1` (already specified). The popup then renders the candidate as a context card, using the card layout from 3.3 at popup width.
2. Use the same three outcomes: Open, Dismiss suggestion, and Escape preserves.

**Done when:** a candidate offered by `Butler.app` renders identically in the Chrome popup and the macOS card.

---

## 11.0 Delivery phases

| Phase | Tasks | Exit check |
|---|---|---|
| **Phase 1: Selection assistant** | 0.0, 1.1–1.3, 2.1–2.2, 3.1–3.3, 3.5–3.6, 4.1, 4.3, 4.4, 5.1, 5.4, 6.1, 6.4, 7.1–7.2, 8.1–8.2, 9.1–9.2 | The selection flow works keyboard-only and with VoiceOver, processing is local only, and Undo is exact. |
| **Phase 2: Active-window awareness** | 4.2, 5.3, 5.5, 3.4, 6.2, 10.1–10.2 | Focused-app and window detection, context cards with confidence and source, per-app controls, privacy dashboard. |
| **Phase 3: Workflow assistant** | 5.2, 6.3, plus planner, audit log and retention controls from `core/macos/task-list-macos.md` | Saved routines run only after confirmation, with scope-change re-confirmation and full history. |

---

## 12.0 Verification checklist (every task)

- [ ] Unit tests for pure logic (reducers, confidence, copy lint); integration tests for AX reading and panels; e2e for the Chrome popup.
- [ ] No new surface takes focus unless the user opened it.
- [ ] No text outside the selection or approved field is read, logged or stored.
- [ ] Light, dark, increased contrast, Reduce Motion and Reduce Transparency screenshots reviewed.
- [ ] `python3 .agents/skills/butler-verify-gate/scripts/run_gate.py` passes; `plans/PROGRESS.md` updated.

---

## 13.0 Delivery status (`feat/uiux-phases`, 2026-12-02)

| Phase | Commit | Built | Verified automatically |
|---|---|---|---|
| Phase 1 | `3e6c879` | 1.1–1.3, 2.1–2.2, 3.1–3.3, 3.5–3.6, 4.1, 4.3, 4.4, 5.1, 5.4, 6.1, 6.4, 7.1–7.2, 8.1–8.2, 9.1–9.2 | Reducer, confidence, sensitivity, diff, placement and contract tests; token contrast and copy lint in CI |
| Phase 2 | `69a5741` | 4.2, 5.3, 5.5, 3.4, 6.2, 10.1–10.2 | Hierarchy and palette tests; panel model tests; Chrome candidate tests and popup e2e |
| Phase 3 | this commit | 5.2, 6.3, history with retention, audit events for routine and consent changes | Routine policy tests; encrypted routine/history persistence; runner confirmation and consent gates |

**Still needs hands-on QA (cannot be automated in this environment):**
- Selection flow in real apps (Mail, Notes, TextEdit, Pages): chip placement, Apply, Undo, host ⌘Z interplay (8.2 step 2 relies on Butler's own Undo; registering with the host app's undo manager through Accessibility is not possible for most apps).
- VoiceOver walkthrough of 6.1 and announcement timing while typing (9.1).
- Instruments check that no Accessibility call runs on the main thread (4.1).
- Light, dark, increased-contrast, Reduce Motion and Reduce Transparency screenshot review of chip, card, confirmation and panel (6.4 snapshot tests are not yet written).
- `axe-core` run on the Chrome popup (9.2).
- On-device model availability: Explain/Improve/Extract need Apple Intelligence on macOS 26; elsewhere Butler shows the Restricted state.

**Known gaps:**
- Chrome Building-mode recordings stay in `chrome.storage.local`; `butler-bridge` has no message type to hand them to macOS, so they cannot become routines yet.
- The Accessibility selection-assistant exception is not yet written into `.agents/rules/macos.md` / `core/macos/AGENTS.md` (needs owner sign-off, see 0.0).
