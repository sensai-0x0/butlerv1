# ADR-0011: Memory domain separation and a governed engineering memory hierarchy on PostgreSQL

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_
- **Related:** ADR-0006 (Mac owns product memory), ADR-0010 (goal memory is a product store)

## Context

Butler keeps two kinds of memory. **Product memory** is what Butler.app learns about its user: habits, taught routines, corrections, records of action, consent (`memory-model.md`, ADR-0006). **Engineering memory** is what the coding agents that build Butler learn: session experiences, reflections, proposed and approved knowledge (`engineering-intelligence/`). They have different owners, consent rules and retention, and mixing them is how customer workflow data ends up in an agent prompt.

The intelligence-layer specification (`docs/intelligence-layer.md` §2, §10) chose a local SQLite file per developer, with shared institutional knowledge as "a logical sharing model, not a shared writable SQLite file". The decisions review settled the remaining questions: one governed model with typed memories and separate scopes; controlled sharing of engineering memory; product memory as a separate data domain; human approval for promotion. The project then chose PostgreSQL rather than SQLite as the engineering store (Supabase considered and shelved for now).

Constraint: Claude Code hooks import `butler_intelligence` from `src/` with a bare `python3` (no virtualenv) and must finish in about 200 ms, so hooks cannot load a database driver or wait on a network round trip.

## Decision

1. **Two domains, separate persistence, access control and retention.** Product memory, including Guided Goals data (ADR-0010), stays in Butler.app's encrypted local store under the Mac's consent rules (ADR-0006); this ADR does not move it. Engineering memory lives in PostgreSQL, schema `butler_intel`. No storage, credentials or code paths are shared. Every engineering table carries a `memory_scope` constrained to `engineering_session` or `engineering_shared`, so a product scope is refused by the database.
2. **One governed model, typed memories, separate scopes** (`domain/memory.py`). Every record sits on one tier, which fixes its type, scope, store and exit:

   | Tier | Type | Scope | Store | Leaves by |
   |---|---|---|---|---|
   | working | task_state | engineering_session | local session journal (JSONL, 0600) | flushed, then deleted; 30-day cap |
   | episodic | episodic | engineering_session | `experiences` | 30-day retention |
   | reflective | episodic (derived) | engineering_session | `reflections` | append-only |
   | candidate | hypothesis | engineering_shared | `candidates` | human approve or reject |
   | knowledge | semantic, procedural, normative | engineering_shared | `knowledge` | superseded or retired, never deleted |

   Type and status are independent. Only the knowledge tier is ever retrieved into agent context. The `memory_hierarchy` view exposes all persistent tiers as one typed surface.
3. **PostgreSQL is the system of record for engineering memory.** SQLite is removed. `butler-intel import-sqlite` migrates an existing store once, preserving ids, versions, provenance and approvals. Selection is by `BUTLER_INTEL_DATABASE_URL` only (a generic `DATABASE_URL` is ignored). Migrations are forward-only, checksummed and serialised by an advisory lock. Everything is schema-qualified and roles are `NOLOGIN` groups, so moving to managed Postgres (Supabase, later) needs configuration, not code.
4. **Hooks never touch the database.** They write the working-memory journal and read a digest-checked snapshot of approved knowledge, both stdlib-only. A detached outbox worker (`butler-intel flush`, started at session start, end and pre-compact) moves journals into Postgres, reflects, proposes candidates, prunes, and refreshes the snapshot. If Postgres is unreachable nothing is lost and nothing blocks.
5. **Governance is enforced twice.** Application policy (`governance/`) and the database: knowledge and candidate content is immutable, status moves only forward, knowledge, candidates, approvals and audit rows cannot be deleted, a reviewer that looks like an agent identity is refused by a CHECK, one active version per key is a unique index, and every governed change writes a content-free audit row. Group roles `butler_intel_agent` (capture, reflect, propose, read) and `butler_intel_reviewer` (adds decide and write knowledge) let a shared server deny agents the ability to approve at the database level.
6. **Promotion stays human.** Only a named human turns a candidate into knowledge (unchanged from `.agents/rules/engineering-intelligence.md`).

## Consequences

- The review and evaluation CLI needs a reachable PostgreSQL (Homebrew, a container, or a shared server). Hooks keep working offline; journals wait for the next flush.
- The package is no longer stdlib-only at runtime: the CLI and worker need `psycopg`. The hook import path stays stdlib-only, enforced by `tests/test_hooks_and_layering.py`.
- Hooks see newly approved knowledge only after the snapshot refreshes (after every CLI change and at each session start). A failed digest or validation check injects nothing (fail closed).
- Tests need PostgreSQL: `tests/pg_server.py` starts a private socket-only cluster when `initdb` is installed, or uses `BUTLER_INTEL_TEST_DATABASE_URL`. CI runs them in a Postgres 16 service container (`engineering-intelligence` job).
- Backups are `pg_dump -n butler_intel`; see `operations/intelligence-postgres.md`.
- A local superuser bypasses the role split. A shared server must give agents a login in `butler_intel_agent` only.
- Kept true by: `tests/test_postgres_store.py` (immutability, append-only, reviewer CHECK, scope CHECK, roles, audit, search parity), the repository contract tests that run on both adapters, and the layering test.

## Alternatives considered

- **Local SQLite per developer (the original spec).** Simple and embedded, but no server-side roles, weak concurrent writers, and sharing would mean file sync. Replaced by project decision.
- **Hooks connect to Postgres directly.** Needs a virtualenv in every hook, adds network latency and a failure mode to every prompt and tool call. Rejected for the journal, snapshot and worker split.
- **Supabase now.** Adds auth, network and hosting decisions before there is more than one writer. Shelved; the schema and roles are compatible.
- **One database for product and engineering memory.** Breaks ADR-0006 and the consent model: revoking learning in Butler must not depend on, or reach into, agent tooling. Rejected.
- **Vector store for retrieval.** Not justified by current corpus size; `tsvector` prefilter plus BM25 keeps results deterministic.
