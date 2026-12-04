---
title: "Workflow Mirror — Functional Spec Index"
source: "../raw-project.md, ../AGENT-PROMPT.md"
---

# Workflow Mirror — Decomposed Functional Specifications

Decomposed from [raw-project.md](file:///Users/nullzero/Metacogna/butler/plans/raw-project.md) and enriched with [AGENT-PROMPT.md](file:///Users/nullzero/Metacogna/butler/plans/AGENT-PROMPT.md) by function so implementation and review agents can load only the domain slices needed for a given task.

| File | Function / Domain | Source Sections | Load When Working On |
|---|---|---|---|
| [01-product-and-principles.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/01-product-and-principles.md) | Product brief, magic moment, v1 non-goals, 10 principles, PoC DoD | §§ 1, 2, 3, 16 | Scoping features, checking non-goals, validating end-to-end user value |
| [02-system-architecture.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/02-system-architecture.md) | Component topology & Chrome/macOS ownership boundaries | § 4 | Designing IPC, deciding where state/logic lives |
| [03-data-model.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/03-data-model.md) | Core entity schemas (`TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `LearningSignal`) | § 5 | Implementing persistence, serialization, or IPC payloads |
| [04-tool-registry.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/04-tool-registry.md) | Typed tool catalog, 15 metadata fields, allow-list & execution rules | § 6 | Building `ToolRegistry`, adapters (`llm`, `notes`, `database`, `web`), or validators |
| [05-workflow-planner.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/05-workflow-planner.md) | DAG plan node schema & human-gated planning rules | § 7 | Building the planner, DAG runner, or approval pause/resume logic |
| [06-permissions-and-safety.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/06-permissions-and-safety.md) | 9-tier permission policy, macOS Keychain/TCC rules, Chrome MV3 permission bounds | § 8 | Implementing policy engine, Keychain storage, or `manifest.json` |
| [07-chrome-extension-spec.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/07-chrome-extension-spec.md) | Chrome MV3 surfaces, capture rules, connector contract | § 9 | Implementing Chrome side panel, context menu, and web connectors |
| [08-macos-companion-spec.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/08-macos-companion-spec.md) | Native macOS menu-bar app services & 6 primary screens | § 10 | Implementing macOS UI screens, store, and host services |
| [09-database-integration.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/09-database-integration.md) | `Projects` database schema & 8 safe-write integration rules | § 11 | Implementing Notion-style schema discovery, field mapping, diff preview, and rollback |
| [10-implementation-roadmap.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/10-implementation-roadmap.md) | Milestones 0–6 deliverables & acceptance criteria | § 12 | Planning sprints, verifying milestone gates |
| [11-evaluation-testing-and-agent-rules.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md) | Metrics, Functional/Safety/Privacy test cases, 15 agent execution rules | §§ 13, 14, 15 | Writing tests, evaluating PoC targets, enforcing agent guardrails |
