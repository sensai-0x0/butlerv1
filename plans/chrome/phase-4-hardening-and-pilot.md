---
title: "Chrome Phase 4 — MV3 Resilience, Privacy Audit & Cross-Tool Pilot"
phase: 4
milestone_ref: "M6"
---

# Chrome Phase 4: MV3 Resilience, Privacy Audit & Cross-Tool Pilot

**Goal:** Harden the Chrome extension against MV3 Service Worker lifecycle edges, verify strict privacy/permission guarantees, and validate the browser-to-macOS workflow with pilot users.

---

## 1. MV3 Lifecycle & `butler-bridge` Failure Resilience (`analysis/butler-bridge.md`)
- **Service Worker suspension/wake:** Verify that when Chrome terminates an idle Service Worker, `butler-bridge-host` exits cleanly (zero orphan processes); on wake, `BridgeClient` reconnects, fetches fresh `hello_ack`, and discards stale pre-sleep `generation` tokens.
- **macOS companion offline:** When `bridge.sock` is unavailable, `BridgeClient` uses bounded backoff and leaves Chrome silently `idle` (no unsolicited error banners). Clicking the toolbar icon explicitly displays `"Butler desktop companion is not running."`
- **Latency verification:** Measure `< 150 ms` p95 from toolbar/shortcut activation to rendered preview in Popup/Side Panel.

## 2. Privacy & Safety Verification (`11-evaluation-testing-and-agent-rules.md`)
- Audit `manifest.json` and runtime network calls:
  - Confirm **zero** forbidden permissions (`tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>`).
  - Confirm **zero** password-input reads, incognito capture (unless explicitly enabled, with learning still off), or background page/clipboard scraping.
  - Confirm selected text and task context are cleared according to `data_retention: "task_only"` and `"Delete local history"` / kill-switch propagation from macOS.
  - Confirm path-free/URL-free diagnostic logs.

## 3. Cross-Tool Pilot Validation (`M3` + `M6`)
- Verify the end-to-end browser-started workflow:
  1. User opens a meeting note in Chrome (e.g., Notion web or local web note).
  2. Invokes `"Start workflow"` or `"Turn selection into workflow"`.
  3. Inspects grounded facts, draft, and `Projects` DB diff in the Side Panel.
  4. Approves the write -> macOS executes schema-checked DB update + follow-up tasks -> Chrome Side Panel displays confirmed result and audit trail in **under 3 minutes**.
- Fold pilot feedback into `plans/PROGRESS.md` and `M6` evaluation targets (`>= 70%` plan acceptance, `>= 80%` write approval, `0` unsafe actions).
