---
title: "Task List — Butler macOS Companion App (`core/macos`)"
branch: "docs/task-lists"
prd: "../../plans/macos/PRD.md"
agents: "./AGENTS.md"
---

# macOS Companion App Task List (`core/macos/`)

Derived from [plans/macos/PRD.md](../../plans/macos/PRD.md), [core/macos/AGENTS.md](./AGENTS.md), and [plans/macos/phase-1..4](../../plans/macos/README.md). Tasks use **`x.0` Parent / `x.y` Child** numbering aligned with Stage 0 (`shared/schemas/`) through Phase 4 (`M6`).

---

## 0.0 Stage 0: Data Models & Cross-Boundary Contracts (Contract-First)
- [x] **0.1 Canonical JSON Schemas:** Lock Draft 2020-12 schemas under `shared/schemas/` (`TaskEnvelope`, `Workflow`, `WorkflowRun`, `PlanStep`, `ToolMetadata`, `ToolCall`, `LearningSignal`, `BridgeEnvelope`, `SourceSnapshot`, `Candidate`, `OpenResult`, `ProjectsRecord`).
- [x] **0.2 `ButlerCore` immutable Swift contracts:** Implement `Codable` + `Sendable` Swift models in `core/macos/Sources/ButlerCore/Contracts/` (`Models.swift`, `JSONValue.swift`) mirroring `shared/schemas/` (add full 15-schema JSON round-trip test coverage as contracts evolve).
- [x] **0.3 Hexagonal port protocols:** Define `ClockPort`, `FileSystemPort`, `StorePort`, `ConsentStorePort`, `LLMClientPort`, `DatabasePort`, and `ActionRunnerPort` in `ButlerCore/Ports/Ports.swift` with zero `AppKit`, `SwiftUI`, or `SQLite` imports.

---

## 1.0 Phase 1: Menu-Bar Host Skeleton & Local Workflow Engine (`M1`)
- [x] **1.1 SwiftPM, Xcode project & `LSUIElement` app skeleton:** Configured `core/macos/Package.swift` (`ButlerCore`, `ButlerMacHostKit`, `ButlerMacHost`, `ButlerBridgeHost`), `core/macos/Butler.xcodeproj` (`Butler.app`, embedded `Contents/Helpers/butler-bridge-host`, `ButlerTests`, shared `Butler` scheme), `Info.plist` (`LSUIElement = YES`), single-instance lock (`NSRunningApplication`), and Hardened Runtime `--options runtime` ad-hoc codesigning (Developer ID + Apple Notarization tracked in `4.1`).
- [x] **1.2 `ButlerCore` 5-state machine:** Implement `Controller` (`idle | evaluating | available | previewing | validating`) with single active `SourceSnapshot`/`Candidate`, monotonic `generation` race protection, 750 ms evaluation deadline, 2-minute expiry, and `Escape` vs `Dismiss` state separation.
- [x] **1.3 Encrypted local SQLite & Keychain:** Stand up `EncryptedStore` (`GRDB` + `CryptoKit` AES-256-GCM envelope encryption under `~/Library/Application Support/Butler/`, `0700`) via a serialized Swift `actor`; store API/OAuth tokens and non-synced `consentGeneration` (`kSecAttrSynchronizable = false`) in `KeychainService` (fail closed on missing consent).
- [x] **1.4 Typed `ToolRegistry` & 6-step gate:** Register tools with all 15 metadata fields (`llm.*`, `notes.*`, `database.*`, `web.*`), enforcing allow-list check, JSON Schema argument validation, dependency check, approval tier check, audit pre-log, and gated dispatch.
- [x] **1.5 DAG `WorkflowPlanner` & LLM validation:** Build DAG planner (`depends_on`, `preconditions`, `risk_level`, `approval_required`, `on_failure`) and schema-validated LLM proposal parser (reject/retry invalid output; never execute directly).
- [x] **1.6 `SafeValidator` & `ActionRunner`:** Enforce canonical `realpath` workspace containment, `https:`/localhost URL allowlists, pre/post-await snapshot rechecks, and zero external writes in Phase 1.
- [x] **1.7 Quiet menu-bar & hotkey surface:** Implement `NSStatusItem` (`Butler · 1` / hidden at `0`, VoiceOver label), Carbon `RegisterEventHotKey` global shortcut (`CarbonHotkeyManager`, zero Accessibility prompt), and `.nonactivatingPanel` `NSPanel` (`NonStealingCapturePanel`, `Escape` restores prior window focus).
- [x] **1.8 Phase 1 verification:** Pass `ButlerCoreTests` & `ButlerMacHostTests` (7 Swift Testing tests passing with Xcode toolchain `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path core/macos`) and `verify_macos.py --run-tests`.

---

## 2.0 Phase 2: End-to-End Vertical (`Meeting note to project update`) & `butler-bridge` (`M2`, `M3`)
- [ ] **2.1 Notes connector:** Implement `notes.read_note`, `notes.search_notes`, `notes.create_note`, and `notes.append_to_note` via official APIs / App Intents / Shortcuts / local files (no `AXUIElement` scraping).
- [ ] **2.2 Grounded LLM pipeline:** Implement `llm.extract_structured_data` (requiring verifiable source-span references for 100% of extracted facts), `llm.summarize`, `llm.critique_draft`, `llm.draft_document`, and `llm.map_fields`.
- [ ] **2.3 Notion-style `Projects` database connector:** Implement `database.describe_schema`, `query_records`, `read_page`, `create_page`, `update_page_properties`, and `append_page_content`, enforcing live schema check before mapping, field-level diff generation, explicit approval gate, pre-write rollback snapshot, and deterministic `idempotency_key`.
- [ ] **2.4 Companion review & audit UIs:** Build Capture Bar, Workflow Proposal (edit/reorder/remove steps), Review Console (linked source spans, draft, field-level edits, explicit `Approve` / `Reject`), Permissions Center (connector scopes & revoke), and Audit Timeline.
- [x] **2.5 `butler-bridge-host` CLI & `BridgeServerActor`:** Built Swift CLI helper translating 4-byte LE `uint32` Chrome Native Messaging stdio frames <-> `0600` UID-verified (`getpeereid`) `~/Library/Application Support/Butler/bridge.sock`; verified live `AF_UNIX` socket round-trip and `context_event -> candidate_offer` + `preview_decision -> action_result` handling.
- [ ] **2.6 Native Messaging registration & `butlerInitiated` guard:** Implement first-run writer for `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json` (pinned `allowed_origins`), handle all `BridgeEnvelope` message types (`hello`..`consent_update`), and stamp `butlerInitiated = true`.
- [ ] **2.7 Canonical vertical PoC gate:** Run `Client call — December 1` -> `Q3 customer onboarding` end-to-end in `< 3 minutes` with `100%` source traceability, `0` unapproved writes, and passing `bridge_doctor.py` round-trip.

---

## 3.0 Phase 3: Workflow Recognition, Memory & Correction Learning (`M4`, `M5`)
- [ ] **3.1 Separated consent-gated memory:** Keep observed transitions, taught workflows, and authorized permissions in distinct tables; default learning to **OFF**; purge immediately on opt-out or `"Delete local history"` via `consentGeneration`.
- [ ] **3.2 Episode clustering & sequence extraction:** Cluster eligible local transitions/runs and propose reusable workflows after 3–5 similar runs with confidence score and plain-language read-back of trigger, scope, and effect (never save or auto-run unconfirmed).
- [ ] **3.3 Workflow Library UI:** List saved workflows with `usage_count`, `confidence`, `version`, last run, edit/reuse controls, and `"Forget this workflow"`.
- [ ] **3.4 `LearningSignal` diff capture:** Record `accept | edit | reject | reorder | remove_step | add_step` signals and compute field-level diffs between `model_output` and `user_correction`.
- [ ] **3.5 Versioned refinement & revert UI:** Propose template, prompt-version, and DB mapping updates upon recurring corrections (applied only on confirmation) alongside `"What we learned"` diff explanations and one-click `Workflow.version` revert.

---

## 4.0 Phase 4: Hardening, Signing, Evaluation & Pilot (`M6`)
- [ ] **4.1 Developer ID signing & notarization:** Sign `Butler.app` + `Contents/Helpers/butler-bridge-host` (Universal `arm64` + `x86_64`, Hardened Runtime), notarize via `notarytool` + `stapler`, and verify clean Gatekeeper launch on a fresh user account.
- [ ] **4.2 Automated Functional, Safety & Privacy suites:** Pass all 12 Functional, 9 Safety, and 6 Privacy scenarios from `plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md` plus concurrency/TOCTOU tests.
- [ ] **4.3 Performance & accessibility QA:** Verify `p95 < 250 ms` trigger-to-chip and `< 150 ms` activation-to-preview; pass keyboard-only, High Contrast, and VoiceOver QA (including `Escape` focus restoration).
- [ ] **4.4 Internal pilot (5–10 users):** Validate `< 3 min` completion, `>= 70%` plan acceptance, `>= 80%` write approval, `>= 90%` extraction precision, `100%` traceability, `0` unsafe actions, and `>= 95%` recovery via `butler-verify-gate`.
