# How the Supervisor works

The Supervisor is Butler's metacognition for its in-app AI: it watches **how** Butler's answers are produced, works out what could be better, and proposes changes that **a person approves**. It never sees what the person asked, what Butler answered, or anything in their memory, and it can never change Butler by itself.

This page describes the function as built and as planned. Rationale lives in the ADRs (0020–0023), rules in `.agents/rules/supervisor.md`, the constitution in [CHARTER.md](CHARTER.md) and [AUTHORITY.md](AUTHORITY.md), and the tables in [PROCESS-LOG.md](PROCESS-LOG.md).

## 1. Three layers and one authority

| Layer | What it is | Component | Authority |
|---|---|---|---|
| Object level | Doing the person's work: chat, summarise, extract, draft, plan | `butler_runtime` workers | Proposes only |
| Operational | How that work is done: model routing, complexity tier, retrieval plan, supervision level, prompt version | `butler_runtime` orchestration, driven by the active **behaviour bundle** | Reads the bundle; cannot change it |
| Meta | Examining the two layers above | `butler_supervisor` (Python, its own process) | Findings and proposals only |
| Governance | Deciding | Swift in `Butler.app` (Touch ID or Mac password, signed approvals) | The only authority |

The rule that ties them together: **the Supervisor observes and proposes; the person decides; Swift disposes.**

## 2. Two memory hierarchies that never mix

| | Product memory (the person's) | Supervisor memory (Butler's memory about itself) |
|---|---|---|
| Owner | Swift, in the encrypted store | `butler_supervisor`, in `supervisor.sqlite` |
| Tiers / types | working, episodic, semantic, procedural | episodic, semantic, procedural, normative, hypothesis, task_state |
| Contents | Notes, history, routines, approved lessons | Events, reflections, findings, proposals, experiments, promoted bundles |
| Who writes | The person (lessons are approved one by one) | The Supervisor, with an `epistemic_status` on every row |
| Can the other read it? | The Supervisor **never** reads it | Product AI never reads it |

The Supervisor's store is the one narrow exception to "Swift owns all storage" (ADR-0020). It holds supervisory data only, is sealed with a key Swift keeps in the Keychain, and its audit table is append-only and hash-chained.

## 3. Per turn: reflection and the reasoning card (S3, shipped)

Every answer from the runtime carries a **turn reflection**: a shape-only record of which memory tiers were asked for, returned and cited, citation coverage, confidence, what was missing, the card status and whether a lesson was offered. The supervision level, set per request, decides how much happens:

| Level | Effect |
|---|---|
| `none` | Nothing beyond the answer |
| `reflect` | Deterministic reflection, no extra model call |
| `card` | After the answer streams, one fast-tier `reflect.card` call writes a **reasoning card** (collapsed by default) and may propose a **lesson** |

A slow or invalid card never costs the person their answer. Lessons are offered only when learning is on, and each one becomes product memory only after the person approves it (`LessonCenter`).

## 4. Observation and ingestion (S4, shipped)

### What is observed

Butler.app turns what it already sees into **shape-only events**: enums, counts, durations, versions and keyed references, never text.

| Event | Produced when | Producer |
|---|---|---|
| `model.call` | Any runtime call finishes (tier, model, prompt and bundle version, tokens, cost, latency, outcome) | `RuntimeTraceRecorder` |
| `turn.reflection` | The answer carried a reflection (linked to its `model.call` by causation) | `RuntimeTraceRecorder` |
| `user.correction` | The person retries, stops an answer, or asks for the larger model | `ConversationViewModel` |
| `lesson.decided` | A lesson is approved, approved after editing, or declined | `LessonCenter` |
| `goal.decided` | A suggested goal is approved or declined | `SuggestedGoalCenter` |
| `memory.search` | The runtime searched memory for context or through the tool (tiers requested, hits per tier, sensitive hits); joined to its turn | `MemorySearchBroker`, `ToolProposalBroker` |
| `tool.proposal` | The runtime proposed a tool and Butler decided (tool name and outcome only); joined to its turn | `ToolProposalBroker` |
| `eval.run`, `approval.decided`, `deployment.recorded` | Contracted now; produced from S6 and S7 | — |

Identifiers are never raw. Sessions, turns, lessons and goals become references keyed by the installation's blind-index key (`EncryptedStore.supervisorRef`): equal inputs give equal references, so the process log can follow a case, but nothing about the original id can be recovered without the key. The runtime names the model request on every host call (`requestId`, set once per call through a context variable), so memory searches and tool proposals carry the same turn reference as that call's `model.call`; a host call that names no request becomes its own case. Optional fields that would not satisfy the contract (an unexpected prompt-version string, for example) are left out rather than sent. `SupervisorEventFactory` is pure and unit-tested; the payload hash is canonical JSON, so Swift and Python compute the same value.

### How it travels

```
RuntimeTraceRecorder ─┐
Conversation, lessons,├─► SupervisorFeed ─► supervisor_outbox ─► SupervisorController ─► stdio frames ─► butler-supervisor-serve
goals, brokers ───────┘   (only when on)    (sealed, bounded)    (drain + backoff)                         (validate, store, project)
```

1. **Outbox.** Events are sealed into `supervisor_outbox` in the encrypted store (migration v11). A model call's telemetry record and its Supervisor events are written **in the same transaction**, so one never exists without the other. The outbox is bounded (10,000; oldest dropped first), and nothing is written while the Supervisor is off.
2. **Delivery.** `SupervisorController` drains up to 100 events every few seconds over the Supervisor's stdin/stdout (4-byte little-endian length + JSON, the same framing as the runtime). Delivery is at least once: a failed batch is deferred with exponential backoff (5 s up to 10 min), and the Supervisor deduplicates by `event_id`.
3. **Ingestion.** `supervisor.ingest` judges each event on its own; one bad event never fails the batch. An event is accepted, a duplicate (same id and hash), or **dead-lettered** with a reason: `invalid_schema` (including any key outside the contract, which is how free text is refused), `payload_hash_mismatch`, `conflicting_duplicate`, `wrong_workspace` or `not_an_object`. Late events are accepted; both `occurred_at` and `recorded_at` are kept.
4. **Process log.** Each accepted event is projected, in the same transaction, into the OCEL 2.0 tables, ready for process mining (`pm_flat_log`, `pm_directly_follows`, `butler-supervisor export-ocel`).
5. **Health.** `supervisor.status` reports mode, event count, dead letters and the largest ingest lag. The settings card shows whether the Supervisor is running and how many observations were delivered.

### The process and its handshake

Butler.app launches `butler-supervisor-serve` (in development through `uv run`, with a scrubbed environment, closed descriptors and a private working directory) and opens with `supervisor.hello`, which carries:

- the 32-byte **store key** (generated once, kept in the Keychain, never on disk elsewhere);
- the **public half** of the Ed25519 approval key (the private half stays in the Keychain; it signs approvals from S7, so the Supervisor can verify an approval but never create one);
- the workspace reference and mode (`observe` in S4);
- the **pinned policy hash**: the Supervisor refuses to start if `docs/supervisor/policy.json` does not match the hash compiled into Butler (`SupervisorPolicy.pinnedSHA256`; a test fails if the two drift, so changing the policy is always a reviewed human change).

Only then is the store opened. A store created for another workspace or with another key refuses to open. Methods of later phases answer `not_allowed`. stdout carries frames only. If the process exits unexpectedly, Butler restarts it with backoff, at most five times.

### Switching it on

The Supervisor is **off by default**. It runs only while the person has turned it on in Settings → Supervisor **and** cloud inference is on; turning either off stops the process and stops recording. Refreshes are serialised, so toggling quickly never launches two processes.

## 5. What comes next

| Phase | Function |
|---|---|
| S5 Reflection | Session-level reflection over evidence bundles through `host.model.generate` (the Supervisor never holds provider keys), with retrieval over its own memory, epistemic downgrade of uncited claims, and a finding lifecycle |
| S6 Proposals and experiments | Improvement proposals with a legal state machine; behaviour bundles (profiles, routing, retrieval plan, prompt-version choice) identified by SHA-256; replay experiments of baseline against candidate with the fake provider |
| S7 Governance | A review sheet, Touch ID or Mac password, an Ed25519 signature bound to the proposal version and diff hash; promotion restarts the runtime on the new bundle; guardrail breaches roll back automatically |
| S8 Repo review | `butler-supervisor` CLI and a read-only architecture audit on pushes to `main` that writes proposals, never code |
| S9 Acceptance | One end-to-end run from observation to rollback and restore, with no unapproved write anywhere |

New prompt text, agents and skills are never promoted in the app; they become repository proposals that a person reviews.

## 6. Running it

```sh
cd core/intelligence/supervisor
uv run --group dev pytest --cov            # package tests (80% gate)
uv run butler-supervisor status             # and doctor, audit-verify, backup, restore, ingest, export-ocel
cd core/macos && swift test --filter "Supervisor"   # factory, client, outbox, controller, real-process round trip
```

The `butler-supervisor` CLI works on a separate **developer** store by default (`~/Library/Application Support/Butler/dev/Supervisor`, key in the Keychain item `com.metacogna.butler.dev` / `butler.supervisor.store.key`). `--store app` inspects the store Butler.app runs (`…/Butler/Supervisor`) **read-only**: the key comes from Butler's own Keychain item (`com.metacogna.butler` / `butler.supervisor.store`), so macOS asks you before the CLI may read it; the store is never created or migrated; its workspace is taken from the store once the key is proven; and `ingest`, `restore` and `backup` (which rotates files in Butler's directory) are refused. `status`, `doctor`, `audit-verify` and `export-ocel` work on both.
