# ADR-0023: Supervisor memory hierarchy with epistemic labels, separate from product memory

- **Status:** Proposed
- **Date:** 2026-12-02
- **Revised:** 2026-12-03, to match the code as built (still Proposed)
- **Deciders:** _pending human review_

## Context

The dossier (section 7) distinguishes episodic, semantic, procedural, normative, hypothesis and task-state memory, and requires observed, inferred, hypothesis, verified and decision to stay separate. The Supervisor's own continuity (known failures, prior findings, past experiments) should improve its later reflections, without mixing with the person's memory.

## Decision

One supervisor_memory table in supervisor.sqlite with memory_type (episodic, semantic, procedural, normative, hypothesis, task_state), epistemic_status (observed, inferred, hypothesis, verified, decision), confidence and its rationale stored separately, evidence links, supersedes, inspected_versions and expires_at, plus an FTS5 index over title and summary. Rows are append-only revisions; lifecycle, links, the three loops and amendment overlays are added by ADR-0027 and ADR-0028. Writers are deterministic:
- each S5 reflection becomes an episodic row (observed);
- the fast loop turns every finding into a hypothesis row with a 30-day expiry and tracks the finding's status;
- semantic or procedural rows are created only when a person approves a `memory_promotion` proposal for a hypothesis (Touch ID; `maintenance/apply.py`);
- planned: promoted bundles and investigation playbooks as procedural rows, the charter and policy mirrored as read-only normative rows, and task-state rows (see the implementation notes).

'verified' requires independent evidence (a deterministic check or an eval run), never model output: grounding downgrades a model's "verified" to observed. Retrieval (FTS5 bm25, then recency; typed; latest revision; unexpired; at most 8; the amended view) feeds only the Supervisor's own supervise.* calls (reflection's prior knowledge reads semantic, hypothesis and procedural rows), framed as untrusted data. Supervisor memory never enters product memory or the worker LLMs' context; workers change only through a promoted bundle.

## Consequences

Two memory hierarchies with different owners and readers (see CHARTER.md). Old conclusions stay attached to the versions they inspected; marking them stale when those versions change is not built yet. No graph or vector store until measured need.

## Alternatives considered

Six separate tables (rejected: same lifecycle, more joins); reusing engineering-intelligence memory (rejected: ADR-0016); vector store (rejected: no measured need).

## Implementation notes (2026-12-03)

What is built, so this proposal is not read as a description of shipped code:
- **Built writers:** reflections become episodic rows; the fast loop writes a hypothesis row for each finding; only an approved `memory.lifecycle` change creates a semantic or procedural row, by promoting a hypothesis (`maintenance/apply.py`).
- **Not built yet:** normative mirrors of the charter and policy, task-state checkpoints, and procedural rows for promoted bundles. The `normative` and `task_state` types and their rules exist in `domain/memory.py`, but nothing writes them. Until a writer exists, no reflection or agent may assume those rows are there.
- **Not built yet:** marking a row stale when a version it inspected changes. Rows keep `inspected_versions`, but nothing compares them yet.

