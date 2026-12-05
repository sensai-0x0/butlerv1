---
title: mem_agent — value review and amendment overlays in the Supervisor's phase epoch
status: implemented and archived; ADR-0028 Accepted
decided: 2026-12-03
builds_on: SUPERVISOR_MEMORY.md, ADR-0027
---

# mem_agent: value review and amendment overlays

## Decisions (user, 2026-12-03)
1. **Scope.** The mem_agent reviews the **Supervisor's own memory only** (`supervisor.sqlite`). Product memory and engineering memory stay out of reach (ADR-0020, ADR-0023, ADR-0027).
2. **When.** It runs in the **phase epoch only** (every 7 days or at a milestone) and reviews memory created or changed in that window. Its calls count against the Supervisor's shared budget (`superviseCallsPerDay`, 20).
3. **Models.** **Opus judges, Sonnet edits.**
   - `supervise.memory_judge` uses the deep tier, Opus 5.5 at high effort. It scores each memory's value and decides keep, amend, merge or retire.
   - `supervise.memory_edit` is pinned to Sonnet 5.5 (`claude-sonnet-5-5`) and drafts the amended text. The runtime tiers contain no Sonnet, so this needs a fixed profile, which has no Gemini fallback.
4. **Amendment overlays.** The original revision is never touched; its sealed hash stays valid.
   - Each amendment is its own record: the fields it changes, the reason, value before and after, author (judge model, editor model, prompt version), and status (`proposed`, `applied`, `withdrawn`, `rejected`).
   - Agents read the **effective view**: the original with its applied amendments on top.
   - Unapproved memory: amendments apply at once.
   - Approved memory (promoted copies, active semantic and procedural rows): an amendment waits for Touch ID, through a `memory_restructure` proposal.
   - Withdrawing an amendment brings the original back.

## Phases
| # | Phase | Owner | Contents |
|---|---|---|---|
| 1 | Amendment domain | this plan | `domain/amendments.py`: `MemoryAmendment` (only title, summary and confidence can change; confidence can never be raised above the original's, since model output is never verification), status moves, and a pure `effective(record, amendments)`. The judge's verdict schema (keep, amend, merge or retire, plus a value score and reason) and the editor's output schema, both validated as untrusted model output. |
| 2 | Storage v3 | this plan | Alembic `0003` and a frozen `schema_v3`: revisioned, sealed `memory_amendments`; a new `amendment` node type and an `amends` link pair. Applied amendments are indexed in FTS, so `search()` matches and returns the effective text, with its signature unchanged. |
| 3 | mem_agent | this plan | `maintenance/mem_agent.py`, called by the phase loop when a host is available. It selects memory touched in the window, capped per epoch. Then: one judge call; editor calls for "amend" verdicts; writes amendments (applied or proposed); merge and retire verdicts become the existing proposals. Each call is recorded against the budget before it is made. Invalid output skips the item and never changes memory. With no host (CLI or dev), the deterministic loops run as today. |
| 4 | Governed amendments | this plan | `apply_approved` learns an `/memory/<id>/amendment` operation: an approved proposal applies the amendment. Withdrawals: on approved memory, by proposal; on unapproved memory, the next judge pass can withdraw one that made things worse. |
| 5 | Runtime, server, Swift | Supervisor session | Profiles `supervise.memory_judge` and `supervise.memory_edit`, plus prompt text. A server method that runs `maintain` with `host_call`, so Butler.app can schedule prunes. Swift accepts the two profiles under supervise consent and budget. |
| 6 | Checks, eval, docs | this plan | `check` additions: amendment on a missing revision; approved memory amended without approval. Eval cases with scripted fake-provider verdicts. ADR (extends ADR-0027). `MEMORY-LOOPS.md`. |

## Progress
| Phase | Status | Commit |
|---|---|---|
| 1 | done: `domain/amendments.py` — `MemoryAmendment` (title, summary, confidence; must change something), status moves, pure `effective()` (applied amendments in order; confidence only ever lowered); judge and editor output schemas, parsed strictly as untrusted (unknown ids, bad ranges and merges without a target are dropped). | see git log |
| 2 | done: Alembic 0003 + frozen `schema_v3`: revisioned, sealed `memory_amendments` (title, summary, confidence in clear for search), FTS over amendment text, an `amends` link pair (amendment → memory), retention guards. `storage/amendments.py` (save, history, for_memory, effective). `search()` keeps its signature, matches original or applied-amendment text and returns the effective view; proposed and withdrawn amendments are never read. | see git log |
| 3 | done: `maintenance/mem_agent.py`, run by the phase loop when `maintain(host=MemAgentHost(...))`: selects memory touched in the window (no normative, nothing gone), one judge call (`supervise.memory_judge`), up to 3 edit calls (`supervise.memory_edit`), applied amendments for unapproved memory and proposed ones for approved memory (promoted or a promoted copy), withdrawal when a memory is judged worse than before its amendment, retire and merge verdicts as proposals. Every call budgeted before it is made (shared `supervise.model_call`); untrusted output dropped. Switch to S5's `ModelBudget` once it lands. | see git log |
| 4 | done: amendments to approved memory become `memory_restructure` proposals with an `/memory/<id>/amendment` operation; withdrawals from approved memory are `withdraw_amendment` proposals. `apply_approved` verifies as before, checks the amendment is still proposed (or applied, for withdrawal) and for this memory, then writes the amendment's status revision (no memory revision needed). The phase loop rejects proposed amendments whose proposal a person closed. | see git log |
| 5 | done: runtime profiles and prompts, the host-backed supervisor.maintain method, and Swift scheduling with consent and a shared call budget. ADR-0028 records the shipped model routing. | see git log |
| 6 | done: `check` (amendment-orphan, unapproved-amendment), re-review window counting amendments, 5 eval scenarios (18 total; manifest regenerated), ADR-0028 (Proposed), MEMORY-LOOPS.md and the Supervisor AGENTS.md. | see git log |
