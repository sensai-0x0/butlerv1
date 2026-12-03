---
title: Butler's memory — decisions and Engineering Memory plan
status: agreed, implementation pending
date: 2026-12-03
owner: Kalastra
scope: all Butler memory domains; implementation scope is engineering memory
model: .agents/memory/butlers-memory.md
related:
  - ADR-0006 (Butler.app owns product memory and consent)
  - ADR-0011 (memory domain separation; engineering memory on PostgreSQL)
  - ADR-0013 (three memory loops)
  - ADR-0020 to ADR-0023 (Supervisor service, store and memory)
open_questions:
  - Keep the old engineering-memory tables read-only during migration, or migrate and replace in one step?
  - Section 5 of butlers-memory.md was derived from accepted ADRs because the source text ended mid-section.
---

# Butler's memory: decisions and Engineering Memory plan

A record of what was decided about Butler's memory, and the agreed plan for reshaping engineering memory. The conceptual model itself (six memory types, five dimensions, domains) is in [`butlers-memory.md`](butlers-memory.md).

## 1. Who owns which memory

"LLM agents" and "user agents" are the same population: the AI agents inside Butler that act for the person.

| Memory | Belongs to | Lives in | Readers |
|---|---|---|---|
| **In-app agents' memory** | The person (agents act for them) | Product side, on the person's Mac, under their consent | The in-app agents, Butler.app |
| **Supervisor memory** | The Supervisor | Its own `supervisor.sqlite` | The Supervisor only |
| **Engineering memory** | The coding agents that build Butler | PostgreSQL (`butler_intel`), shared by the dev team | Coding agents; people approve |

Separation rules:
- The Supervisor never reads the in-app agents' memory, and the in-app agents never read the Supervisor's.
- Neither touches engineering memory, and no user data enters engineering memory.
- Engineering memory needs no per-agent-population split; it serves coding agents only.

## 2. Storage choices

| Domain | Store | Why |
|---|---|---|
| Supervisor | **SQLite**, production-ready | Runs on the person's Mac with a single writer. Zero operations, already hardened (0600/0700, sealed evidence, append-only triggers, hash-chained audit). OCEL export is itself SQLite. Alembic keeps a later move to Postgres a migration, not a rewrite. |
| Product (incl. in-app agents) | Butler.app's encrypted on-device store | Personal data stays on the device under the person's consent. |
| Engineering | **PostgreSQL** | Shared across developers and agents; roles, constraints and triggers enforce governance. |

SQLite would stop fitting the Supervisor only if one Supervisor served many people or devices, had several heavy writers, or needed database-enforced roles. None of these is the current design.

**No NoSQL.** Process-mining tools need a structured event log, and Postgres handles the volume. Events will be modelled as OCEL 2.0 (the same model the Supervisor's process log uses) so process mining and machine learning can be added later without a redesign.

## 3. Engineering Memory plan (agreed, not yet built)

1. **Core plus typed tables, keyed by UUIDs.**
   - One core record per memory holds the five dimensions: type, scope, authority, lifecycle and provenance.
   - Each of the six types has its own detail table: episodes, semantic facts, procedures, norms, hypotheses, tasks.
   - A typed links table records relationships: evidence for, evidence against, derived from, promoted to, supersedes, depends on.
   - Existing data migrates forward with nothing lost.
2. **OCEL-ready episodes.** Events, objects and event-object links in the OCEL 2.0 shape, with UUIDs and an export command. Machine learning on the process log comes later.
3. **Task state in Postgres.**
   - Tasks and subtasks, owner, status, blockers and checkpoints.
   - Fed by the local journal through the background flush; hooks stay offline.
   - Finished tasks expire; abandoned tasks are marked as abandoned.
4. **Normative register.** A read-only mirror of the ADRs and rules, rebuilt from the files. Never edited in the database; rules change only by commit.
5. **Hypotheses with a full lifecycle.**
   - Statuses: open, investigating, supported, refuted, promoted, rejected.
   - Evidence for and against, a verification method, and recorded results.
   - Promotion to semantic, procedural or normative still needs a named person.
6. **Supervisor `AGENTS.md`** (documentation only). Record the Supervisor's role in the memory model, the separation rules above, and its hypothesis lifecycle. Its schema is owned by the session building the Supervisor; coordinate before editing.

Delivery: test-first on a feature branch, merged into `develop`, following `.claude/rules/collaboration.md`.

## 4. Governance that does not change

- Agents propose; a named person promotes. Model output alone never verifies anything.
- The Supervisor governs how memory *improves*; it does not own memory or rewrite it.
- Instruction artefacts (`AGENTS.md`, `CLAUDE.md`, rules, skills, charters, this file) change only by human-reviewed commits.
