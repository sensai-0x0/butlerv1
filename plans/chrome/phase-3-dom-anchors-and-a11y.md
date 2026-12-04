---
title: "Chrome Phase 3 ([MVP] -> [PROD]) — Non-Invasive Anchors, Explicit Selection & WCAG 2.2"
phase: 3
milestone_ref: "M3, M5"
---

# Chrome Phase 3: Non-Invasive Anchoring & Accessibility

**Goal:** Enable precise source-span highlights and optional selection-based entry without ever mutating host DOM trees, degrading typing latency, or failing accessibility standards.

---

## 1. Zero-Wrapper DOM Rendering (`analysis/architecture-chrome.md`, `docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md`)
- Run an isolated-world (`ISOLATED`) content script that **never injects persistent wrapper elements** (`<span>`, `<mark>`, etc.) into editable or host DOM text.
- When highlighting a verified prose/source span (e.g., showing which sentence in a web note produced an extracted decision):
  - Use the native **`CSS.highlights` (CSS Custom Highlight API)** with `Range` objects (`::highlight(butler-context)`).
  - Pair any visual underline/highlight with a **named accessible control** (`Context` / `Evidence`) rather than making decorative text spans act as clickable buttons.

## 2. Fail-Closed Anchor Stability (`docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md`)
- Anchor spans using **W3C Web Annotation Data Model** attributes: `domVersion`, quoted exact text, and local prefix/suffix context.
- Re-anchor after dynamic page updates using `MutationObserver` scheduled strictly via **`requestIdleCallback`** (and only while a candidate/citation is active—never synchronously inside `input`, `keydown`, or `compositionupdate`).
- If an anchor match becomes ambiguous or missing, **fail closed** and remove the visual highlight rather than pointing at the wrong phrase.

## 3. Explicit Selection Command (`Butler: Inspect Selection`)
- Keep passive cues and selection actions strictly separate:
  - Drag-selecting text on a web page must **never** pop up a floating menu, intercept copy, or transmit page content.
  - Provide an explicit command/context-menu entry (`Butler: Inspect Selection`) that captures the range only when invoked.

## 4. WCAG 2.2 Accessibility Gates (`analysis/architecture-chrome.md`)
- **WCAG 2.5.8 (Target Size):** All owned buttons/controls in Popup, Side Panel, and any owned popover must be at least **`24 x 24` CSS px** (subject to inline exceptions).
- **WCAG 1.4.13 (Hover or Focus Content):** Any supplemental card/popover triggered on hover/focus must be dismissible (`Esc`), hoverable, and persistent until dismissed/unhovered.
- **Full keyboard & screen-reader parity:** Test zoom (`200%`), reflow, high contrast, predictable tab order, and screen-reader announcements across Popup and Side Panel.

## Exit Criteria
- [ ] Zero wrapper DOM nodes injected into host pages or `contenteditable` editors; input-latency benchmark shows zero measurable typing lag on large pages.
- [ ] Ambiguous DOM mutations cleanly drop highlights without pointing to stale text.
- [ ] All owned UI surfaces pass WCAG 2.2 `1.4.13`, `2.5.8`, keyboard-only navigation, and screen-reader QA.
