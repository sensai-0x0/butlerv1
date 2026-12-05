---
title: Supervisor memory — governed records and three loops on each prune
status: implemented and archived (7 phases); ADR-0027 Accepted
decided: 2026-12-03
---

# Supervisor memory: governed records and three loops

## Decisions (user, 2026-12-03)
1. Supervisor observations and memory changes stay in **`supervisor.sqlite`**, governed the way engineering memory is: typed records, typed links, a hypothesis lifecycle, append-and-supersede, an audit trail, and changes to approved memory only after a person approves (Touch ID, through Swift). ADR-0020/0023 separation is kept.
2. The Supervisor gets **its own three loops** (fast, session, phase). It never touches engineering memory or product memory.
3. Each loop knows its **periodicity**. Every prune runs the loops that are **due** and reports the ones skipped and when they are next due.

## What already exists (S4)
- `supervisor_memory`, revisioned (append and supersede), with six types and `epistemic_status`; `findings`, `reflections`, `evidence_records`; evidence links for findings and proposals only.
- Append-only triggers; deletion only through governed retention (`storage/retention.py::purge_events`, 180 days) under the maintenance flag; a hash-chained `audit_events`.
- `improvement_proposals` → signed `approval_decisions` (Touch ID or password, bound to the diff hash). The approval class **`memory.lifecycle`** already exists for "superseding or expiring an approved lesson; reclassifying its tier".

## Gaps against engineering memory
| Engineering memory has | Supervisor memory lacks |
|---|---|
| Typed links between any records (evidence for/against, supersedes, promoted to, derived from) | Links only from findings and proposals to evidence |
| Hypothesis lifecycle (open → investigating → supported/refuted → promoted/rejected; expiry) | Epistemic status only; no lifecycle state |
| Loops with cadence (ADR-0013) | No loops; prune deletes events only |
| Integrity checks and memory eval | Audit-chain verification only |
| Every change to approved memory goes through a reviewer | `memory.lifecycle` exists in policy but nothing applies it |

## Phases
| # | Phase | Contents |
|---|---|---|
| 1 | Loop model | `domain/loops.py`: `MemoryLoop` (fast, session, phase); `LoopSpec` (period, trigger, what it reads and writes); `LoopRun`; pure `due_loops(now, last_runs, ended_sessions, milestone)`. Defaults: fast on every prune; session when at least one session ended since its last run; phase after 7 days or at a milestone marker. Constants, not `policy.json` (human-owned). |
| 2 | Storage v2 | New migration and `schema_v2` (v1 stays frozen): `loop_runs` (append-only, permanent, audited); `memory_links` (typed, allowed pairs enforced); `lifecycle` on `supervisor_memory` revisions. |
| 3 | Prune cycle | `maintain(store, now)`: governed retention, then the due loops, in audited steps; returns ran, skipped and next due. `butler-supervisor maintain` for Butler.app's schedule. |
| 4 | Loop work (deterministic, no model) | **Fast**: new findings become hypothesis memory (deduplicated by signature, with expiry and evidence links). **Session**: per ended session, evidence moves hypotheses to supported or refuted (a new revision; never an edit). **Phase**: expire overdue hypotheses, find duplicates and contradictions, and draft `memory.lifecycle` proposals to promote, supersede or expire. Model-written reflection stays S5. |
| 5 | Governed changes | Approved memory changes only by applying an approved `memory.lifecycle` proposal: verify the signed decision and diff hash, write the new revision and its `supersedes` link, and audit. The Supervisor never self-approves. |
| 6 | Checks and eval | `butler-supervisor check`: overdue hypotheses, dangling links, promoted memory without an approval, audit chain. Deterministic eval cases for each loop. |
| 7 | ADR and docs | ADR (Proposed) extending ADR-0023; the Supervisor's `AGENTS.md`, `docs/supervisor/SUPERVISOR.md`, `.agents/rules/supervisor.md`, `butlers-memory.md` §6. |

## Coordination (agreed with the Supervisor session, 2026-12-03)
- **Split.** This plan builds the loops, storage v2 (Alembic `0002`; `schema_v1` stays frozen), `maintain`, `check`, `memory_links` and lifecycle. The Supervisor session keeps S5 (reflection) and S7 (approval and signing) on `feat/supervisor-s5`.
- **Off-limits (S5 files):** `api/server.py`, `api/protocol.py`, `application/evidence.py`, `application/detectors.py`, `application/reflect.py`, policy loading and budgets, the `supervisor_reflection` eval, and the Swift SupervisorClient. If `maintain` needs a server method, tell that session first.
- **Finding → memory lifecycle** (findings are the frozen S1 contract in `domain/reflections.py`). Enforced by the loops:

  | Finding status | Memory lifecycle |
  |---|---|
  | identified | open |
  | investigating | investigating |
  | substantiated | supported |
  | disputed | refuted |
  | superseded | superseded |
  | resolved | no change; the phase loop proposes retiring the row (`memory_retirement`), never edits it |

  `promoted` and `rejected` need governance; `expired` comes from expiry.
- **Who writes what.** S5 writes findings and one episodic memory row per reflection, and no hypothesis memory. Turning findings into hypothesis memory is the fast loop's job.
- **Approved changes** use the existing `ImprovementProposal` types `memory_retirement` and `memory_restructure`. S7 records `approval_decisions` (Ed25519 over proposal id, version, diff hash and expiry; public key from hello). This plan applies only approved decisions, and verifies each one itself.
- **Search.** Keep `storage/memory_search.search()`'s signature; exclude refuted, rejected and expired rows there.

## Progress
| Phase | Status | Commit |
|---|---|---|
| 1 | done: `domain/loops.py` (fast every prune; session per ended session; phase every 7 days or at a milestone; `due_loops` gives due, reason, next due) and `domain/lifecycle.py` (hypothesis and record states, legal moves, governed states, search exclusions, the agreed finding mapping). | see git log |
| 2 | done: Alembic 0002 + frozen `schema_v2` (v1 untouched): `supervisor_memory.lifecycle` (NULL on pre-v2 rows = type default), `memory_links` + `memory_link_pairs` (pairs enforced by trigger, parity-tested with the domain), permanent `loop_runs`. Lifecycle is part of the sealed record (`SupervisorMemoryRecord.lifecycle`, schema regenerated). `search()` signature unchanged; excludes refuted, rejected, expired, retired, superseded. | see git log |
| 3 | done: `maintenance/maintain.py`: governed retention, then each due loop; every run, skip and failure recorded in `loop_runs` and audited with reason and next due time; failures recorded by exception class only and never stop the other loops. Session trigger = new session-scoped reflections (S5). CLI `maintain [--milestone]` (refused on the app store) and read-only `loops`. Lifecycle adjusted for FindingBook: hypotheses can be retired (governed) and reopen to investigating. | see git log |
| 4 | done: `maintenance/fast.py` (one hypothesis row per finding, lifecycle follows the finding via the agreed mapping; governed moves blocked), `session.py` (new session reflections linked as evidence to their hypotheses; S5 episodic rows linked derived_from), `phase.py` (expiry revisions; duplicate and contradiction links; drafts memory_promotion, memory_retirement and memory_restructure proposals, status awaiting_approval, linked `proposes`). Deterministic and idempotent. | see git log |
| 5 | done: `maintenance/apply.py::apply_approved(store, proposal_id, public_key)` verifies the approval itself (approved; class, version and diff hash match; unexpired; `signing_key_id` = SHA-256 of the raw Ed25519 key; signature over `signing_payload()`), then the baseline revision and a legal move; writes new revisions and links (promotion creates a semantic copy linked `promoted_to`; restructure links `supersedes`); audits applied and refused; idempotent. Promoted hypotheses leave search (their copy is searched). Wiring to the server is S7. | see git log |
| 6 | done: `butler-supervisor check` (errors: illegal lifecycle moves, governed states without an applied approval, dangling links; warnings: overdue hypotheses, failed or overdue loops, never maintained; exit 1 on errors). Eval: `evals/memory_loops.jsonl`, 12 deterministic scenarios across periodicity, lifecycle, governance and consolidation, replayed on a throwaway store with real Ed25519 approvals (`python -m butler_supervisor.maintenance.evaluate`); a test requires all to pass. Key id pinned to the vector shared with Swift. | see git log |
| 7 | done: ADR-0027 (Proposed; awaiting a person), `docs/supervisor/MEMORY-LOOPS.md` (people and agents), a section in the Supervisor AGENTS.md, `.agents/rules/supervisor.md` §2, `butlers-memory.md` §6. SUPERVISOR.md left to the S5 session (asked for a pointer). | see git log |
