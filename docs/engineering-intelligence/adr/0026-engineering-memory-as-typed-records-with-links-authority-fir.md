# ADR-0026: Engineering memory as typed records with links, authority-first retrieval and integrity checks

- **Status:** Accepted (Kalastra, 2026-12-03)
- **Date:** 2026-12-03
- **Deciders:** Kalastra

## Context

ADR-0011 moved engineering memory to PostgreSQL with one table per tier (experiences, candidates, knowledge). The six memory types and five dimensions (type, storage tier, lifecycle, authority, scope) in .agents/memory/butlers-memory.md need a schema that holds every type, relates records to each other, ranks by authority, and can be checked and evaluated. Process mining of episodes was asked for later, without a separate event store.

## Decision

Every record has a UUID core row in memory_records (memory_type, memory_scope, authority, lifecycle) and a typed detail row: episodes, hypotheses, semantic_facts, procedures, norms, tasks, reflections, phase_reviews. Typed memory_links (evidence_for/against, promoted_to, supersedes, derived_from, produced, ...) relate them, with allowed type pairs enforced by a trigger that mirrors domain/link.py. Hypotheses follow a full lifecycle (open, investigating, supported, refuted, then approved or rejected only by a reviewer). Task state lives in Postgres (tasks). ADRs and rules are mirrored read-only into normative_sources; retrieval lists accepted ADRs and in-force rules first and annotates memory that is contested, under revision or cites a superseded ADR, and hooks get the same view through snapshot format 3. Episodes export as OCEL 2.0 (export-ocel) instead of a NoSQL store. Specialist agents may own non-normative memory (agent column), never rules or decisions. butler-intel check / check-files and eval-memory verify integrity and memory quality. The compatibility views kept for the pre-0004 names are retired (migration 0010).

## Consequences

Pros: one place per type with typed relations; governance enforced by triggers and roles as before; contradictions are surfaced, not hidden; process mining needs no second store; integrity and memory quality are gated in CI and the verify gate. Cons: ten forward-only migrations to apply (take a pg_dump first); ad-hoc SQL on experiences/candidates/knowledge must move to the typed tables, knowledge_versions or memory_hierarchy; snapshot format bumps invalidate older snapshots until the next flush.

## Alternatives considered

Keep three tier tables and add columns (rejected: no home for tasks, norms or typed links). A NoSQL/event store for episodes (deferred: OCEL export covers process mining). Writable normative memory in the database (rejected: ADR and rule files stay the source; the register is a mirror). Keep the compatibility views (rejected: nothing reads them and they hide the typed model).
