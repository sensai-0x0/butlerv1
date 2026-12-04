---
title: "macOS Phase 2 — Vertical Workflow & butler-bridge Server"
phase: 2
milestone_ref: "M2, M3"
---

# macOS Phase 2: End-to-End Vertical & `butler-bridge` Server

**Goal:** Deliver the complete `"Meeting note to project update"` vertical workflow on macOS using the canonical `Q3 customer onboarding` fixture, and stand up the `butler-bridge` local IPC server so Chrome MV3 can participate in workflows.

---

## 1. Vertical Connectors & Grounding (`plans/AGENT-PROMPT.md`, `04-tool-registry.md`)
- **Notes Connector (Prefer official Apple Notes/Shortcuts/App Intents/files over accessibility UI):**
  - Implement `notes.read_note`, `notes.search_notes`, `notes.create_note`, `notes.append_to_note`.
- **LLM Pipeline (Proposal-only, schema-validated):**
  - `llm.extract_structured_data`: Extract decisions, owners, deadlines, risks, and action items—**every extracted fact must carry a verifiable source span/reference** (100% traceability).
  - `llm.summarize`, `llm.critique_draft`, `llm.draft_document`: Draft project update using user structure (preview + approval).
  - `llm.map_fields`: Map extracted facts to target database properties (preview + approval).

## 2. Notion-Style `Projects` Database Integration (`09-database-integration.md`)
- Implement `database.describe_schema`, `database.query_records`, `database.read_page`, `database.create_page`, `database.update_page_properties`, `database.append_page_content`.
- Enforce the **8 mandatory integration rules**:
  1. Call `database.describe_schema` before any mapping or write.
  2. Validate every field against live `Projects` schema (`Project`, `Status`, `Owner`, `Due date`, `Decisions`, `Risks`, `Action items`, `Source note`, `Last updated`).
  3. Reject unsupported/incompatible field types before preview.
  4. Render a field-level diff preview before commit.
  5. Pause at explicit human approval before `create_page` or `update_page_properties`.
  6. Save a pre-write rollback snapshot before committing.
  7. Attach deterministic idempotency keys `(task_id, target_record, operation)`.

## 3. Native Companion Screens (`08-macos-companion-spec.md`)
Build the initial three interactive screens inside the non-intrusive macOS console / `NSPanel`:
1. **Capture Bar:** Accept selected text, file, URL, or typed intent; show detected context; offer matching workflow.
2. **Workflow Proposal:** Show DAG plan steps with risk badges; let user edit, reorder, remove, or cancel steps.
3. **Review Console:** Show extracted facts linked to source spans, generated draft, `Projects` field mapping, and exact field-level diff preview with per-field editing and explicit `Approve` / `Reject` buttons (never ambiguous `Continue`).
4. **Permissions Center & Audit Timeline (v1 baseline):** Show connected apps/scopes (with revoke/re-auth) and chronological log of every plan, tool call, approval, edit, and rollback.

## 4. `butler-bridge` Server & Native Messaging Host (`analysis/butler-bridge.md`)
- Build CLI helper `Butler.app/Contents/Helpers/butler-bridge-host` (signed with same Team ID) translating Chrome 4-byte LE length-prefixed stdin/stdout JSON frames to/from a Unix domain socket.
- Implement `BridgeServerActor` listening on `~/Library/Application Support/Butler/bridge.sock` (`0600` permissions, verifying peer UID via `LOCAL_PEERCRED` / `getpeereid`).
- Add first-run installer/helper to write `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json` pinned to exact extension `allowed_origins`.
- Implement typed `BridgeEnvelope` handlers: `hello`/`hello_ack`, `context_event`, `candidate_offer`/`candidate_clear`, `preview_decision`, `execute_action`/`action_result`, and `consent_update`.
- Stamp all Butler-triggered navigations/opens with `butlerInitiated: true` so neither macOS nor Chrome self-trains on Butler actions.

## Exit Criteria
- [ ] Canonical `Client call — December 1` fixture produces `Q3 customer onboarding` proposal, `Projects` field mapping, diff preview, approved DB record write, and follow-up tasks in **under 3 minutes**.
- [ ] Every extracted fact includes a valid source reference (`100%`).
- [ ] Unapproved or schema-mismatched writes never commit; rerun of an idempotent write is safely deduplicated.
- [ ] `butler-bridge` passes bidirectional `hello` -> `context_event` -> `candidate_offer` -> `preview_decision` round-trip with Chrome MV3.
