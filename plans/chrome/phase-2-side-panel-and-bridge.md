---
title: "Chrome Phase 2 ([MVP]) — Side Panel Console, butler-bridge Client & Connectors"
phase: 2
milestone_ref: "M3"
---

# Chrome Phase 2 (`[MVP]`): Side Panel, `butler-bridge` & Connectors

**Goal:** Connect Chrome MV3 to the authoritative macOS companion via `butler-bridge`, deliver the full Side Panel review console, and ship scoped web connectors (Notion web + one work tool).

---

## 1. `butler-bridge` Client (`analysis/butler-bridge.md`)
- Implement `BridgeClient` in the MV3 Service Worker using `chrome.runtime.connectNative("com.metacogna.butler.bridge")`:
  - Send `hello` on connect; receive `hello_ack` (`enabled`, `learningEnabled`, `consentGeneration`).
  - Relay explicit user-captured context as `context_event` (building a `TaskEnvelope` origin/input without retaining excess page text).
  - Receive `candidate_offer` / `candidate_clear` and `consent_update`; immediately clear badges/state if `enabled === false` or `consentGeneration` changes.
  - Send `preview_decision` (`open | dismiss | cancel`) and handle `execute_action` / `action_result`.
  - Pass `butlerInitiated: true` on any Butler-driven tab focus/open so neither runtime trains on its own navigation.

## 2. Side Panel Workflow Console (`07-chrome-extension-spec.md`)
Build `ui/sidepanel.*` opened by `"Start workflow"`, `"Turn selection into workflow"`, or shortcut:
- Displays:
  - Detected intent and proposed DAG workflow steps (editable/reorderable/removable before execution).
  - Extracted facts with clickable **source citations**.
  - Generated project-update draft and **field-level database-write preview**.
  - Explicit controls: `Approve`, `Edit`, `Change target`, `Cancel`, plus live **audit trail** for the active task.
- Pre-publish ready candidates from macOS so opening the popup/panel stays **< 150 ms**.

## 3. Connector Badge & Typed Web Connectors (`07-chrome-extension-spec.md`, `analysis/architecture-chrome.md`)
- Implement **Connector Badge** indicating whether the current URL matches a supported connector and its active permission scope.
- Implement `ChromeActionRunner` (the sole browser-side executor, revalidating `generation`, tab identity, and allowlisted `https:` / localhost URLs):
  - Support `web.open_url`, tab focus, and `web.draft_content` (staging drafts only—never auto-submitting forms/comments).
- Ship scoped connectors conforming to the typed connector contract (`preferred_transport: "api"`, `write_policy: "approval_required"`, `data_retention: "task_only"`):
  - **Notion web** (or Notion API via macOS companion).
  - **One additional work tool:** Linear (`https://linear.app/*`), Jira, or Google Docs, gated by user-granted `optional_host_permissions`.
  - **Zero generic cross-site DOM automation.**

## Exit Criteria
- [ ] User captures the `Client call — December 1` note from Chrome, reviews the DAG plan, citations, draft, and field-level `Projects` diff in the Side Panel, and executes an approved update via macOS `butler-bridge`.
- [ ] Unapproved writes never execute; cancelling/editing in the Side Panel updates the macOS `TaskEnvelope` and audit trail.
- [ ] Connector Badge accurately reflects scope; zero broad host permissions requested.
