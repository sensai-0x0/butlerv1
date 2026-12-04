---
title: "02. System Architecture & Component Boundaries"
source: "../raw-project.md (§ 4)"
---

# System Architecture & Component Boundaries

## 1. High-Level Topology

```text
Chrome Extension (Thin Capture & Review Layer)
├── Selection and page-context capture
├── Side-panel workflow console
├── Web connector adapters
└── Task Envelope transport  ──(Chrome Native Messaging)──┐
                                                        ▼
macOS Companion App (Authoritative Core)
├── Universal capture services
├── Context assembler
├── Workflow recognizer
├── Planner / orchestrator
├── Tool adapter registry
├── Policy and permission engine
├── Approval UI
├── Artifact and event store
└── Learning and evaluation service
```

---

## 2. Architectural Boundary

### Chrome Extension Responsibilities
- Thin capture-and-review layer only.
- Captures user-invoked context (selection, page title/URL, explicit visible text).
- Renders proposed plans, artifacts, field-level previews, approval controls, and audit trails in the side panel.
- Hosts scoped web connector adapters.
- Transports `Task Envelope` payloads to/from the macOS companion app via **Chrome Native Messaging**.

### macOS Companion App Ownership
The macOS companion app exclusively owns:
- **Workflow planning** and **LLM orchestration**
- **Workflow memory** and learning signals
- **Credentials** (Keychain / secure local storage)
- **Permissions** and policy enforcement
- **Audit logs**
- **Native app integrations** (Notes, Shortcuts, App Intents, Notion API)
- **Rollback and recovery** snapshots
