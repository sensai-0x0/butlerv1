# ADR-0023: Supervisor memory hierarchy with epistemic labels, separate from product memory

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The dossier (section 7) distinguishes episodic, semantic, procedural, normative, hypothesis and task-state memory, and requires observed, inferred, hypothesis, verified and decision to stay separate. The Supervisor's own continuity (known failures, prior findings, past experiments) should improve its later reflections, without mixing with the person's memory.

## Decision

One supervisor_memory table in supervisor.sqlite with memory_type (episodic, semantic, procedural, normative, hypothesis, task_state), epistemic_status (observed, inferred, hypothesis, verified, decision), confidence and its rationale stored separately, evidence links, supersedes, inspected_versions and expires_at, plus an FTS5 index over title and summary. Writers are deterministic: reflections become episodic; substantiated findings semantic; unverified findings and proposals hypothesis (with expiry); promoted bundles and investigation playbooks procedural; charter and policy mirrored as read-only normative rows. 'verified' requires a deterministic check or an eval run, never model output. Retrieval (FTS5 + recency, typed, top 8) feeds only the Supervisor's own supervise.* calls, framed as untrusted data. Supervisor memory never enters product memory or the worker LLMs' context; workers change only through a promoted bundle.

## Consequences

Two memory hierarchies with different owners and readers (see CHARTER.md). Old conclusions stay attached to the versions they inspected and are marked stale when versions change. No graph or vector store until measured need.

## Alternatives considered

Six separate tables (rejected: same lifecycle, more joins); reusing engineering-intelligence memory (rejected: ADR-0016); vector store (rejected: no measured need).

## Implementation notes (2026-12-03)

What is built, so this proposal is not read as a description of shipped code:
- **Built writers:** reflections become episodic rows; findings and memory loops write semantic and hypothesis rows; an approved `memory.lifecycle` change can promote a row to semantic or procedural (`maintenance/apply.py`).
- **Not built yet:** normative mirrors of the charter and policy, task-state checkpoints, and procedural rows for promoted bundles. The `normative` and `task_state` types and their rules exist in `domain/memory.py`, but nothing writes them. Until a writer exists, no reflection or agent may assume those rows are there.

