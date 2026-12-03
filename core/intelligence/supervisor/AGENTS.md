# AGENTS.md — `butler_supervisor`

This file applies to this directory and takes precedence over the root `AGENTS.md` here.

Status: **S9 (slice accepted), known gaps closed** (`docs/supervisor/SUPERVISOR.md` §9). Multi-record writes go through `Store.unit_of_work`; bundle changes stay inside `application/scope.py`. While a host call is open, methods that could make their own (`CALLS_THE_HOST`) are refused as retryable: keep it that way. Earlier: how it works: `docs/supervisor/SUPERVISOR.md` §5–§8. `repo_review.py` only reads the repository and reports proposals; `cli_views.py` has no approve or promote and refuses writes on Butler.app's store. Earlier, S7: governance. The Supervisor verifies approvals (`application/governance.py`, public key from hello) and deployments, and monitors guardrails (`application/monitor.py`); it can never sign, approve, promote or roll back itself. Earlier, S6: Candidates start from the runtime's default bundle and must be runnable by the runtime; the Supervisor never moves a proposal past `awaiting_approval` (`application/proposals.py` enforces it); protected datasets change only with `butler-supervisor-datasets --write` in a reviewed commit. Earlier, S5: `application/` holds the reflection pipeline (policy, evidence, detectors, grounding, findings, reflect, triggers); model output is never trusted (re-labelled in `grounding.py`) and never counts as verification; `butler-supervisor-eval` must stay at 1.0. Earlier, S4: observation and ingestion. `butler-supervisor-serve` (`api/server.py`, `api/framing.py`) is the stdio process Butler.app launches: stdout carries frames only, keys arrive only in `supervisor.hello`, unbuilt methods answer `not_allowed`. Earlier, S2: the sovereign store and process log (`docs/supervisor/PROCESS-LOG.md`). `storage/schema_v1.py` and `processlog/catalog_v1.py` are frozen: change them only through new versions and a new migration. Previously, S1: `butler_supervisor.domain` and `butler_supervisor.api.protocol` are the source of truth for `shared/schemas/supervisor/` (`uv run butler-supervisor-schemas --write`, checked by the verify gate). Storage, ingestion, reflection, experiments and governance come in S2–S7. Read these in order:
1. `docs/supervisor/CHARTER.md`, then `AUTHORITY.md` and `policy.json`
2. ADR-0020 to ADR-0023 in `docs/engineering-intelligence/adr/`
3. `.agents/rules/supervisor.md`
4. `docs/supervisor/TASKS.md` and `DOSSIER.md`. Read each one's Butler mapping first.

Ground rules once code exists:
- The Supervisor never reads product memory, never holds provider keys, and never approves or promotes anything.
- Ingestion is shape-only. History is append and supersede, never update or delete.
- `epistemic_status` is required on every finding and memory row.
- Only `butler_supervisor → butler_runtime` imports are allowed. Never import `butler_intelligence`.
- Use bun for any JavaScript and uv for Python. Tests are deterministic: use an injected clock and the fake provider, with no network.

## The Supervisor's role in Butler's memory

Butler has three memory domains. They share the six memory types (`.agents/memory/butlers-memory.md`) but never share storage, code paths or authority.

| Domain | Store | Who writes | Who approves |
|---|---|---|---|
| Product memory | Butler.app `EncryptedStore` | Swift `ButlerCore` | the person, in the app |
| Engineering memory | PostgreSQL `butler_intel` (ADR-0011) | coding agents propose via `butler-intel` | a named human reviewer |
| **Supervisor memory** | `supervisor.sqlite`, owned by `butler_supervisor` (ADR-0020, ADR-0023) | the Supervisor | the person, through Swift with Touch ID |

**Boundaries**
- The Supervisor receives shape-only events. It never reads product memory and never reads or writes engineering memory: no `butler_intelligence` import and no `butler_intel` connection.
- Its memory is supervisory only: events, findings, reflections, investigation checkpoints, proposed behaviour bundles, and read-only mirrors of the charter and policy.
- It changes Butler only through behaviour bundles that Swift promotes after Touch ID (ADR-0022). Nothing it writes becomes product behaviour or engineering knowledge on its own.

**The six types in `supervisor.sqlite`** (`domain/memory.py`)

| Type | Holds | Rule (enforced in `SupervisorMemoryRecord`) |
|---|---|---|
| episodic | events and reflections | needs evidence |
| hypothesis | unverified findings and proposals | needs evidence and must expire |
| semantic | substantiated or verified findings | never `hypothesis` or `decision` |
| procedural | promoted bundles, investigation playbooks | needs evidence |
| normative | charter and policy, read-only mirrors of human-owned files | only `decision`, only from a policy source |
| task_state | investigation checkpoints | needs evidence |

On every type, `decision` is reserved for normative mirrors, and `verified` requires independent evidence (model output never counts).

**Hypothesis lifecycle.** This is the same discipline as engineering memory, with Supervisor labels:
1. **Open.** A finding is recorded as `hypothesis`, with evidence refs, a confidence rationale and an expiry.
2. **Investigating.** The Supervisor tests it against later events and experiments. It records task-state checkpoints and never edits the original row.
3. **Supported or refuted.** A new row supersedes the old one: `inferred`, or `verified` once independent evidence exists, or a refutation. History is append-and-supersede, never update or delete.
4. **Promoted or rejected.** Only a person decides, in Swift with Touch ID (`AUTHORITY.md`, `memory.lifecycle`). An unpromoted hypothesis expires and is never presented as fact.

**Engineering lessons about the Supervisor.** A pitfall found while building it belongs in engineering memory. The coding agent proposes it with `butler-intel propose`, or `--agent <specialist>` for specialist-only detail, under human review. The Supervisor runtime never writes those lessons itself.

**Governed memory and the three loops (ADR-0027, `docs/supervisor/MEMORY-LOOPS.md`).**
- Each prune (`maintain`) runs governed retention, then only the loops that are due:
  - fast: every prune;
  - session: once per ended session;
  - phase: every 7 days, or at a milestone.
  Each run or skip goes into `loop_runs` with its reason and next due time.
- Memory rows carry a lifecycle and typed `memory_links`. Never edit a row: write a new revision.
- Governed states (promoted, rejected, retired) and any change to promoted memory happen only through `maintenance/apply.py::apply_approved`. It verifies the Touch ID-signed approval itself.
- Changing a loop: add a case to `evals/memory_loops.jsonl` first. `butler-supervisor check` must stay free of errors.
- **mem_agent (ADR-0028):**
  - In the phase epoch, Opus judges memory value and Sonnet drafts amendments.
  - Amendments are overlays on the untouched original.
  - Approved memory is amended only through a Touch ID-approved `memory_restructure` proposal.
  - Model output is untrusted, and every call is budgeted before it is made.
