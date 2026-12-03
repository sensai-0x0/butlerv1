# ADR-0024: sensai-osint: governed, compounding OSINT investigations as a plugin with an admin-only background mode

- **Status:** Proposed
- **Date:** 2026-12-03
- **Deciders:** _pending human review_

## Context

The product owner wants OSINT on named entities (organisations, infrastructure, public figures, private people with a lawful basis, and self-exposure audits), composable multi-step workflows over the installed and additional tools, information that compounds across steps, an ethics hook for grey areas, cases kept in PostgreSQL until deleted, admin-only access, quiet background collection whose results inform workflow suggestions, and a way to test the Supervisor's reasoning about when to trigger a collection cycle. The Supervisor's charter forbids it from receiving content, and the repository forbids surveillance features.

## Decision

Ship OSINT as the Claude Code plugin plugins/sensai-osint with its own engine (sensai_osint), separate from the Supervisor and the product runtime. One engine enforces every step: a case (purpose, lawful basis, evidence, scope) → the ethics policy (hard limits deny; grey areas pause for a Touch ID decision with a reason) → a sandboxed tool run (Seatbelt, no shell, scrubbed env) → typed findings → output screening (special-category data, minors and precise location dropped; home addresses and stray personal contacts held) → a PostgreSQL entity graph (dedicated socket-only cluster, person values and attributes sealed per row, keyed-HMAC entity keys, append-only hash-chained audit). Seven skills: osint-case, osint-infrastructure, osint-organisation, osint-person, osint-pivot (compounding planner and playbooks), osint-report (cloud-safe export withholds person data), osint-tooling. A PreToolUse hook asks before direct OSINT tool use, allowing pauses, keeping held findings, opening person cases, active probes and deletes. Access is admin-only: one allow-listed address (SHA-256 digest in code), password set at first login and stored as a scrypt hash in admin_users, lockout, Keychain-held session and a revocable background token. Background cycles run only for organisation and infrastructure watch targets, never for people, and never prompt: grey steps queue for the admin. A deterministic trigger policy over shape-only signals decides when a cycle is due; every decision and its signals are logged, and labelled scenarios score any reasoner, which is the benchmark for the Supervisor's own reasoning. Findings feed workflow suggestions.

## Consequences

Running external tools from this repository is a Gen 3-like capability, scoped to an admin-only plugin; Butler.app does not run OSINT itself until a later ADR wires suggestions into the product. Person investigations carry legal and safety risk, mitigated by lawful basis, evidence, Touch ID, hard limits and never automating them. New dependencies: PostgreSQL 16, psycopg, keyring, cryptography, httpx; tools are installed only on first use with approval. The Supervisor receives only shape-only cycle and decision signals, consistent with ADR-0020.

## Alternatives considered

Inside the Supervisor (rejected: breaks its no-content guarantee); background collection on people (rejected: covert profiling without a recorded basis); SQLite store (rejected by the product owner in favour of PostgreSQL); a model-only trigger reasoner (kept as a future candidate, scored against the same scenarios; the deterministic policy stays the baseline).
