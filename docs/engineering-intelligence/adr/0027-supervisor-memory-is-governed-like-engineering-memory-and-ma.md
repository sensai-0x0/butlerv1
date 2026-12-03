# ADR-0027: Supervisor memory is governed like engineering memory and maintained by three periodic loops

- **Status:** Accepted (Kalastra, 2026-12-03)
- **Date:** 2026-12-03
- **Deciders:** Kalastra

## Context

ADR-0023 gave the Supervisor six memory types in supervisor.sqlite, with epistemic labels and supersession, but no lifecycle, no typed links between records and no maintenance. The user asked that the Supervisor's observations and memory changes be recorded and managed like other memory, and that three loops, each aware of its own period, run every time the Supervisor prunes. The separation of the three memory domains (product, engineering, Supervisor) stays as decided in ADR-0011 and ADR-0020.

## Decision

Schema v2 (Alembic 0002; v1 frozen) adds a lifecycle on each memory revision, typed memory_links whose allowed pairs are enforced by a trigger, and permanent loop_runs. maintain() runs governed retention, then each due loop. Fast runs every prune: findings become hypothesis memory, and the agreed finding-to-lifecycle mapping moves them. Session runs once per ended session: reflection evidence is linked. Phase runs every 7 days or at a milestone: it expires overdue rows, links duplicates and contradictions, and drafts memory.lifecycle proposals. Every run and skip is recorded with its reason and next due time. Governed states change only through apply_approved(), which verifies the Ed25519-signed approval itself. butler-supervisor check and a deterministic scenario eval guard it.

## Consequences

Pros: Supervisor memory has the same discipline as engineering memory without sharing its store, and works in the shipped app; the periodicity is visible in the data; nothing reaches an approved state without the person. Cons: a second schema version to maintain; promotion creates a copy (sem-*) so searches see one row; the session loop depends on S5 writing one reflection per ended session.

## Alternatives considered

Record Supervisor memory in the engineering PostgreSQL store (rejected by the user; breaks the domain separation and PostgreSQL is not in the shipped app). Drive the engineering memory loops from the Supervisor (rejected: product code would reach dev-time memory). Run all three loops on every prune (rejected: phase reviews would be empty; periodicity is the point). A new memory.lifecycle proposal type (rejected: the existing memory_promotion, memory_retirement and memory_restructure types suffice).
