# ADR-0007: Sovereign Supervisor service and store (butler_supervisor)

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The product owner asked for a metacognitive Supervisor that observes Butler's in-app AI, reflects, diagnoses, proposes and tests improvements under human governance (docs/supervisor/TASKS.md, DOSSIER.md). It needs its own authoritative record (sovereign data). Today Swift is the only storage authority and the Python runtime never opens a database (ADR-0001, R6).

## Decision

Add a separate Python package and process, butler_supervisor, in core/intelligence/supervisor/ (own pyproject, uv, Python 3.12). Butler.app launches and supervises it like the runtime (stdio length-prefixed frames, hardened launch), only when cloud consent and the Supervisor setting are both on (off by default). As an explicit, narrow exception to 'Swift is the only storage authority', it owns supervisor.sqlite (SQLite + FTS5, SQLAlchemy 2, Alembic, WAL, foreign keys, integrity checks), holding supervisory data only. Evidence payloads are sealed with AES-GCM using a key Butler.app creates, keeps in the Keychain and passes at supervisor.hello. The audit table is append-only (blocking triggers) and hash-chained. The Supervisor never opens EncryptedStore, never holds provider keys (model calls go through host.model.generate to the runtime), never writes the repository, policy, evals, Keychain or bundles. butler_supervisor may import butler_runtime as a library (experiments); butler_runtime must never import butler_supervisor; neither may import butler_intelligence. Isolation tests enforce all three.

## Consequences

Second supervised Python process (memory, startup) started lazily. New dependencies: SQLAlchemy, Alembic, cryptography, pinned in uv.lock. Swift gains SupervisorProcess, SupervisorOutbox and SupervisorGovernor. Rules in .agents/rules/supervisor.md; CLAUDE.md guardrail exception extended.

## Alternatives considered

Swift-owned second GRDB database with Python only interpreting (rejected by the product owner: the Supervisor should own its record and its domain model in one place); storing supervisory data in EncryptedStore (rejected: violates domain separation); LangSmith as the store (rejected: external, not canonical, ADR-0005).
