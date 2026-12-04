---
title: "Butler / Workflow Mirror — Phased Chrome Extension Plan"
sources:
  - "../../analysis/01-extension-steps.md"
  - "../../analysis/architecture-chrome.md"
  - "../../analysis/butler-bridge.md"
  - "../AGENT-PROMPT.md"
  - "../workflow-mirror/06-permissions-and-safety.md"
  - "../workflow-mirror/07-chrome-extension-spec.md"
---

# Phased Plan — Butler Chrome Extension (Manifest V3)

> **MVP PRD:** See [core/chrome/PRD.md](file:///Users/nullzero/Metacogna/butler/core/chrome/PRD.md) for the contract-first MVP PRD covering `core/chrome/`, Stage 0 Zod/TypeScript contracts, phased functional requirements, and distribution targets.

The Chrome extension is a **thin, least-privilege capture-and-review surface** paired with the authoritative macOS companion app over `butler-bridge` (`chrome.runtime.connectNative`). It strictly obeys Butler's **reveal, then decide** UX contract and browser performance/accessibility guardrails.

## Phase Overview

| Phase | Focus | Key References |
|---|---|---|
| [phase-1-mv3-proto-and-capture.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-1-mv3-proto-and-capture.md) | `[PROTO]` MV3 manifest, explicit capture (`Start workflow` / context menu / shortcut), toolbar badge + `Esc`-safe popup, 7-case keyboard smoke test | `analysis/01-extension-steps.md`, `plans/AGENT-PROMPT.md`, `plans/workflow-mirror/06–07` |
| [phase-2-side-panel-and-bridge.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-2-side-panel-and-bridge.md) | `BridgeClient` (`connectNative`), Side Panel workflow console (DAG, citations, field-level diff previews, approvals, audit), `ChromeActionRunner`, Notion web + 1 connector | `analysis/butler-bridge.md`, `analysis/architecture-chrome.md`, `plans/workflow-mirror/07` |
| [phase-3-dom-anchors-and-a11y.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-3-dom-anchors-and-a11y.md) | Zero-wrapper DOM rendering (`CSS.highlights`), W3C Web Annotation fail-closed anchoring, off-keystroke `requestIdleCallback` invalidation, explicit `Inspect Selection`, WCAG 2.2 | `analysis/architecture-chrome.md`, `docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md` |
| [phase-4-hardening-and-pilot.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-4-hardening-and-pilot.md) | MV3 Service Worker sleep/wake resilience, offline-macOS graceful idle, permission/privacy audit, `<150ms` preview latency, cross-tool pilot | `analysis/butler-bridge.md`, `plans/workflow-mirror/10` (`M3`) & `11` |

## Non-Negotiable Chrome Manifest & Runtime Rules
- **Allowed baseline permissions only:** `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging` (plus narrow `optional_host_permissions` for explicit user-enabled connectors).
- **Forbidden in v1:** `tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>` / broad `host_permissions`.
- **Zero passive surveillance or DOM mutation:** Never wrap editable page text with DOM nodes, never trigger menus on drag-select, and never run detection synchronously on keystrokes/IME composition.
- **No generic DOM automation in v1:** Use typed web connectors (`preferred_transport: "api"`) with explicit approval before any external write.
