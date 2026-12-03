# Butler Supervisor Rules (`butler_supervisor`)

Applies to `core/intelligence/supervisor/`, `shared/schemas/supervisor/`, `docs/supervisor/`, and the Swift `Supervisor*` types in `core/macos/`.

- **Decisions:** ADR-0020 to ADR-0023 in `docs/engineering-intelligence/adr/`.
- **Constitution:** `docs/supervisor/CHARTER.md`, `AUTHORITY.md`, `policy.json`.
- **Background:** `docs/supervisor/DOSSIER.md` and `TASKS.md`. Each opens with a Butler mapping. Where a mapping and an ADR disagree, the ADR wins.

The Supervisor is Butler's metacognitive layer for its **in-app** AI. It is not the dev-time engineering intelligence (`engineering-intelligence/`, `butler_intelligence`), and it never touches it.

## 1. Authority
- **Observe broadly, act never.** The Supervisor may append to its own store and propose. Only Swift approves, signs, promotes and rolls back. It does so after LocalAuthentication, with Ed25519 signatures bound to the diff hash (ADR-0022).
- The Supervisor **never**:
  - opens `EncryptedStore` or reads product memory;
  - holds provider keys;
  - writes to the repository, `policy.json`, `evals/`, the Keychain or bundle files;
  - changes guardrails, approval classes or retention.
- `policy.json` is human-owned and Butler.app pins its hash. A change to it is a human pull request, never a proposal.
- The Supervisor reaches models only through `host.model.generate` with `supervise.*` profiles. Swift rejects any other profile.
- Imports:
  - `butler_supervisor` may import `butler_runtime`, as a library for experiments.
  - `butler_runtime` must never import `butler_supervisor`.
  - Neither may import `butler_intelligence`.
  - Isolation tests enforce all three.

## 2. Data
- **Shape-only ingestion.** Every event is checked against `shared/schemas/supervisor/SupervisorEvent.schema.json` with an allow-list of payload keys. Anything else is dead-lettered. Events never carry message text, answers, snippets, paths, URLs, tool arguments or credentials. Request and session ids are hashed with an installation-specific key before they are ingested.
- **Sovereign store.**
  - `supervisor.sqlite`, file mode 0600 in a 0700 directory.
  - Alembic migrations only, never ad-hoc DDL.
  - Foreign keys on, WAL, integrity check at startup.
  - Evidence payloads sealed with AES-GCM.
- **Immutable history.**
  - Append-only tables are protected by triggers.
  - Corrections supersede earlier rows; they never update or delete them.
  - The audit table is hash-chained.
- **Two memory hierarchies** (ADR-0021, ADR-0023):
  - Product memory tiers (working, episodic, semantic, procedural) live in `EncryptedStore`, belong to the person, and the Supervisor never reads them.
  - Supervisor memory types (episodic, semantic, procedural, normative, hypothesis, task_state) live in `supervisor_memory`, and the worker LLMs never read them.
- **Governed Supervisor memory** (ADR-0027, `docs/supervisor/MEMORY-LOOPS.md`):
  - Every memory revision has a lifecycle, and records are related by typed `memory_links`.
  - Each prune runs the fast, session and phase loops when they are due.
  - Promotion, rejection and retirement happen only by applying a verified, approved `memory.lifecycle` proposal.

## 3. Epistemics
- Every finding, reflection claim and memory row carries `epistemic_status`: observed, inferred, hypothesis, verified or decision. Confidence and its rationale are stored separately.
- A factual claim without an evidence id is downgraded to `hypothesis`.
- `verified` needs a deterministic check or an eval run. Model output never counts as verification.
- Findings record the versions they inspected (commit, `bundleVersion`, `promptVersion`, dataset). If any of those versions changes, the finding is marked stale.

## 4. Change classes
- In-app changes are limited to **behaviour bundles**: profiles and tiers using models from the shipped table, the retrieval plan, the choice among shipped prompt versions, supervision defaults, and guardrails fixed at approval. Approved-lesson lifecycle changes are also allowed. All of these follow the classes in `policy.json`.
- New prompt text, agents, skills, and schema, evaluation or architecture changes are **repository reports**. They are never applied in the app.
- A bundle may never touch privacy, consent, credentials, sensitivity rules, guardrails, approval classes, retention or the policy.

## 5. Experiments and evaluation
- Experiments run in-process with the FakeProvider over versioned replay fixtures. They have no credentials, no product store and no network.
- Golden sets are protected by `core/intelligence/evals/manifest.sha256`, which the verify gate checks. The Supervisor cannot edit expected outcomes.
- A proposal reaches `awaiting_approval` only with a passed experiment for its exact diff hash.

## 6. Cost and triggers
- Reflection runs at session end and on thresholds, never on every event. `supervise.*` calls stay within `policy.json` budgets.

## 7. Contracts
- Change a domain model, then run `uv run butler-supervisor-schemas --write` and update the fixtures in `shared/schemas/fixtures/supervisor/<Schema>/` and the Swift mirrors in `core/macos/Sources/ButlerIntelligenceHost/Metacognition/`, all in one change. Swift and Python must produce the same canonical bytes. `SupervisorContractTests` checks the payload hashes and the approval signing digest.
- Event payloads stay float-free so canonical JSON is identical in both languages. Bundles are hashed as exact canonical bytes and never re-serialised in Swift.

## 8. Store and process log
- Schema changes go through a new frozen `schema_vN.py` / `catalog_vN.py` and an Alembic migration. Never edit a released version. The migrated-schema drift test must stay green.
- Never UPDATE or DELETE append-only rows. History changes by appending a revision. Only `storage/retention.py` may purge, under the maintenance flag, with an audit entry.
- Every write that changes supervisory state appends an audit entry in the same transaction.
- Process-log attributes stay shape-only. A new activity or attribute is a catalog change and needs review against `DATA-CLASSIFICATION.md`.

## 9. Verification
- `cd core/intelligence/supervisor && uv run --group dev pytest --cov` (80% gate) and `ruff check`.
- `alembic upgrade head`, then `butler-supervisor doctor`.
- `validate_fixtures.py`, which covers `shared/schemas/supervisor/`.
- `verify_macos.py --run-tests`, the verify gate, and the security audit.
- Every prohibited action in `CHARTER.md` has a negative test.
