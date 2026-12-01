---
title: "1. Steps for an Extension (VS Code Baseline & Chrome Extension Mapping)"
source_docs:
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md"
---

# 1. Steps for Building a Butler Extension

The `docs/processed` documents prescribe a staged build methodology—**`[PROTO]` -> `[MVP]` -> `[PROD]`**—designed to prove the **notice -> inspect -> choose** loop before adding learning, inline cues, or cross-tool orchestration.

Below are the concrete steps as specified for the **VS Code extension**, followed by how those exact steps map to a **Chrome extension (Manifest V3)**.

---

## Part A: VS Code Extension Steps (Directly Specified in `docs/processed`)

### Stage 1: `[PROTO]` — Prove the Loop Tonight (Single-Module Prototype)
From [butler-ux-build-report-from-one-suggestion-to-a-production-system.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md):

1. **Scaffold & prove host activation:**
   - Run `npx --package yo --package generator-code -- yo code` in a scratch folder (desktop JavaScript extension, unbundled).
   - Keep `engines.vscode`, `main`, and `.vscode/launch.json`. Launch Extension Development Host (`F5`) and verify the default Hello World command runs cleanly.
2. **Create an isolated two-file demo workspace:**
   - Create `src/checkout/totals.ts` (containing a small `calculateTotal` function) and `tests/checkout/totals.test.ts` (a comment is sufficient; no compiler or test runner needed).
   - Disable Auto Save in the demo workspace so deliberate saves drive the flow.
3. **Wire manifest & single-command end-to-end path:**
   - Configure `package.json` with `"activationEvents": ["onStartupFinished"]` and contribute one command: `butler.showSuggestion` (`"Butler: Show Suggestion"`).
   - Implement the single-module starter (`extension.js`):
     - Create one right-aligned native status bar item (`Butler · 1`, accessible label `"Butler, 1 suggestion for the active file"`), hidden by default.
     - On `onDidSaveTextDocument`: verify active document, `file` URI scheme, exact fixture source path, target existence via `vscode.workspace.fs.stat`, and absence of a version dismissal in `WeakMap`; guard async work with a monotonic `epoch` counter.
     - Clear candidate and increment `epoch` on any `onDidChangeTextDocument` content change or `onDidChangeActiveTextEditor`.
     - In `butler.showSuggestion`: guard re-entry with `previewOpen`, revalidate candidate currency and target existence, open native `showQuickPick` with two explicit rows (`Open test file` + `Dismiss suggestion`), or show `"No suggestion for the active file"`.
4. **Run the 7-case keyboard smoke test (before styling or adding features):**
   - Typing without saving -> no chip/popup.
   - Saving `totals.ts` -> chip appears without stealing focus; chip and Command Palette open identical picker.
   - `Escape` -> closes picker, opens nothing, chip remains.
   - `Open test file` -> opens only the target file (`{ preview: true }`), runs no command.
   - `Dismiss suggestion` -> hides chip; repeat save without edit does not re-show.
   - Edit source / switch editors / delete target -> invalidates cue; deleted target cannot open.
   - Save unrelated file or workspace without fixture -> no proactive cue; Command Palette still responds cleanly.

---

### Stage 2: `[MVP]` — Modularize, Add Deterministic Rules & Opt-In Learning
From [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):

1. **Split the prototype into clean module boundaries:**
   - `extension.ts` + `host/events.ts`: Activation, subscriptions, `will-save` / `did-save` classification (short-lived marker with 5 s max pairing age; ignore `AfterDelay`/`FocusOut` Auto Save), editor/config adapters.
   - `core/controller.ts` + `core/policy.ts`: State machine (`idle -> evaluating -> available -> previewing -> validating`), single current `SourceSnapshot` & `Candidate`, generation counter, 750 ms evaluation deadline, 2-minute expiry, priority, and suppression.
   - `rules/relatedTest.ts`: Deterministic layout probes (`tests/.../*.test.ts(x)` and `src/.../*.test.ts(x)`), canonical symlink deduplication, strict abstention on 0, 2+, or inconclusive I/O errors.
   - `host/safeFiles.ts` + `host/actionRunner.ts`: Path-component containment validation (rejecting traversal, external symlinks, directories, non-regular files) + single `openExistingFile` runner with pre/post-await snapshot rechecks and non-modal stale/missing feedback *only* after explicit user action.
   - `host/chip.ts` + `host/preview.ts`: Native status item and `createQuickPick` lifecycle (centralized accept/hide/dispose ownership).
   - **Gate:** Re-run the live keyboard flow against the preserved fixture before starting learning work.
2. **Add the local learning slice (`Open usual next file`):**
   - `learning/sampler.ts`: 30-second post-save observation window; record at most the first transition to a different eligible text file (`.ts`, `.tsx`, `.md`, `.json`, excluding hidden/build/sensitive `.env*` paths) in the same root while focused; freeze/cancel before any Butler-triggered open so Butler never trains on itself.
   - `learning/store.ts`: Bounded `workspaceState` persistence partitioned by root identity (max 100 source buckets/root, max 10 `{ targetPath, day }` records/bucket, 14-day retention), schema validation failing closed to empty, consent-generation tracking, and immediate invalidation + deletion on opt-out.
   - `rules/usualNext.ts`: Empirical threshold (>= 4 observations, >= 3 for unique winner across >= 2 calendar days, >= 75% share).
   - **Gate:** Unit-test with injected fake clock and seeded histories; verify zero writes before opt-in and zero self-training.
3. **Evaluate cue treatments & run release gates:**
   - Optionally test neutral gutter marker vs labeled CodeLens (`Butler: Related test`) behind a prototype flag against the chip-only baseline (8-user formative study, >= 6/8 unaided discovery/interpretation).
   - Enforce Workspace Trust + local-only guards (disable in Restricted Mode, remote, virtual/web workspaces).
   - Package a pinned `.vsix`, smoke-test separately on Cursor (without claiming Day-1 compatibility), and pass high-contrast + real screen-reader QA.

---

### Stage 3: `[PROD]` — Scale Safely (Future Beyond MVP)
From [butler-ux-build-report-from-one-suggestion-to-a-production-system.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md):
- Multi-candidate review queue (companion view with scoped counts).
- Explicit `Butler: Inspect Selection` command (range captured only on explicit invocation).
- Mutating suggestions with diffs, affected paths, stale-state blocking, and `Apply local edit` + undo.
- Multi-step / cross-tool workflows (`Preview workflow` showing every step, destination, data leaving machine, irreversibility, and separate approval).
- Natural-language rule teaching (Gen 2) and audit trails / regression checks.

---

## Part B: Mapping These Steps to a Chrome Extension (MV3)

While `docs/processed` specifies the prototype in VS Code, its web/browser guidance (Grammarly browser extension, Superhuman Go / Inline Intelligence, CSS Custom Highlight API, W3C Web Annotation Data Model, WCAG 2.2) translates directly into an equivalent **Chrome Extension build sequence**:

1. **`[PROTO]` Scaffold & Host Activation (Chrome MV3):**
   - Create `manifest.json` (MV3) with minimal permissions (`activeTab`, `storage`, `nativeMessaging` when paired with `butler-bridge`), a background Service Worker, and one command shortcut (`_execute_action` / `show-suggestion`).
   - Prove the passive cue using the extension **action badge** (`Butler` / `1` on the toolbar icon—analogous to the VS Code status bar chip) and a **Toolbar Popup** as the native Quick-Pick equivalent (title, destination/action, checkable reason, `Open` / `Dismiss`, `Esc` closes without dismissing).
   - Test on a single isolated local fixture page (e.g., a static local PR/issue/docs fixture) before requesting broad host permissions.
2. **`[MVP]` Modularize & Enforce Browser-Specific Guardrails:**
   - Separate `background/` (controller, state machine, generation tokens, suppression, `butler-bridge` client) from `content/` (read-only context detector, strictly off the keystroke/input path) and `ui/` (Popup or Chrome Side Panel for preview/review).
   - **Do NOT inject wrapper markup into page text** (per Grammarly's compatibility & input-lag findings cited in `docs/processed`). Use the **CSS Custom Highlight API** or non-mutating overlay anchors tied to document/DOM version + local text context; fail closed if ambiguous.
   - Meet **WCAG 2.2** requirements cited in `docs/processed`: `1.4.13` (dismissible, hoverable, persistent cards) and `2.5.8` (at least `24 x 24` CSS px pointer targets for owned controls).
   - Keep `Inspect Selection` strictly explicit (button/command), never triggered automatically on drag-select.
3. **`[PROD]` Bridge & Cross-Tool Workflows:**
   - Connect the MV3 Service Worker to the macOS host via `chrome.runtime.connectNative` (`butler-bridge`) so browser context and IDE/macOS context participate in bounded Gen 2/Gen 3 handoffs with explicit approval before any form submit, comment post, or external mutation.
