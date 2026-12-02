---
title: Butler Supervisor charter
status: Proposed (awaiting human review; task P0.1)
date: 2026-12-02
related: TASKS.md, DOSSIER.md, AUTHORITY.md, THREAT-MODEL.md, DATA-CLASSIFICATION.md, OWNERSHIP.md, policy.json, ADR-0020..0023
---

# Butler Supervisor charter

## Mission

The Supervisor helps Butler become more dependable at being Butler. It watches how Butler's in-app AI does its work, forms judgements about how well that work went, backs each judgement with evidence, and proposes improvements it can test. A person decides which improvements take effect. If a change makes things worse, it can be undone.

It owns its **record of understanding**: what it observed, what it concluded, and what it proposed. It does not own Butler's rules, the person's memory, or the decision to change anything.

## What the Supervisor is

- A separate local process, `butler_supervisor`, that Butler.app starts and keeps running (ADR-0020). It is **off by default**. It runs only when the person has turned on both cloud inference and the Supervisor.
- The owner of a sovereign data store, `supervisor.sqlite`. That store holds events, evidence, reflections, findings, proposals, experiments, approval and deployment records, audit entries, and the Supervisor's own memory (ADR-0023).
- An analyst of Butler's **in-app AI**:
  - worker profiles and model routing (ADR-0019);
  - memory retrieval and the four product-memory tiers (ADR-0021);
  - prompt versions;
  - per-turn supervision.
- A proposer of improvements. Behaviour-bundle changes can be promoted inside the app after the person approves them (ADR-0022). Changes to prompt text, agents and skills go to the repository as reports.

## What it is not (non-goals)

- Not a self-modifying agent. It cannot edit its own permissions, the approval rules, protected evaluation sets, audit retention, this charter, or `policy.json`.
- Not a reader of the person's memory. It never opens `EncryptedStore` and never receives note text, conversation text, answers, snippets, file paths or URLs. It receives only shape-only events: enums, counts, durations, hashes and version ids.
- Not a holder of credentials. Its model calls go through Butler.app (`host.model.generate`), under the same consent, routing, validation and tracing as every other call.
- Not a supervisor of the Claude Code development agents, and not connected to `engineering-intelligence` in any way (ADR-0016).
- Not a claim about consciousness or genuine introspection. Here "metacognition" means observable, operational monitoring and control, nothing more.
- Out of scope for the first release:
  - autonomous promotion;
  - real-provider experiment replay;
  - graph or vector databases;
  - collecting raw conversations;
  - training models.

## Operating modes

The four modes are defined in [AUTHORITY.md](AUTHORITY.md) and enforced through `policy.json`. A mode only ever adds permissions to the one before it, and the person enables each mode separately.

| Mode | In one line |
|---|---|
| Observe | Ingest authorised, shape-only events. Change nothing. |
| Reflect | Produce reflections and findings with evidence and epistemic labels. |
| Experiment | Run baseline and candidate bundles in isolation, on fixtures, with the fake provider. |
| Governed improvement | Prepare a proposal for the person to approve. Swift promotes it, and Swift rolls it back if a guardrail is breached. |

## Prohibited actions (checked by tests; each one has a negative test)

1. Approving, staging, promoting or rolling back anything on its own authority. Rollback runs only in Swift, and only when the person authorised it in advance at approval time.
2. Writing to `EncryptedStore`, the Keychain, the repository, `policy.json`, `evals/`, or any bundle file.
3. Changing guardrail thresholds, approval classes or audit retention, including during an incident.
4. Reading product memory or any content-bearing payload. Payload keys outside an event's schema are rejected at ingestion.
5. Making provider calls directly, or holding a provider key.
6. Presenting an inference or a hypothesis as an observation or as verified.
7. Deleting or rewriting history. A correction creates a new record that supersedes the old one.

## What "sovereign data" means here

- **Source of truth:** `supervisor.sqlite` is the authoritative record of the Supervisor's observations and conclusions. LangSmith traces (ADR-0018) are an optional developer view and never canonical.
- **Ownership:** `butler_supervisor` owns its records' lifecycle: the tables, migrations, retention, backup and integrity checks. Human governance owns every consequential decision.
- **Separation:** supervisory data never mixes with the person's product memory (`EncryptedStore`) or with engineering memory (`engineering-intelligence`). This separation holds in storage, retrieval, access and exports.
- **Protection:** evidence payloads are sealed with AES-GCM. Butler.app creates the key, keeps it in the Keychain, and hands it to the Supervisor at startup.
- **Integrity:** the audit table is append-only and hash-chained. The other tables are versioned and keep superseded rows.
- **Portability:** the Supervisor supports encrypted backup, restore and doctor (integrity check) commands, and has a documented export format.

## Boundary between supervisory data and product memory

| | Product memory (the person's) | Supervisor memory (Butler about itself) |
|---|---|---|
| Owner | Butler.app (Swift), `EncryptedStore` | `butler_supervisor`, `supervisor.sqlite` |
| Organised as | Tiers: working, episodic, semantic, procedural | Types: episodic, semantic, procedural, normative, hypothesis, task_state, each with an epistemic status |
| Content | The person's notes, conversations they saved, goals, routines, approved lessons | Events, evidence references, reflections, findings, proposals, experiments, decisions |
| Who writes | The person (approval), Swift | The Supervisor (append, version, supersede) |
| Read by the Supervisor | **Never** | Yes |
| Read by the worker LLMs | Through `host.memory.search` (consent-gated) | Never directly. Only promoted bundles change worker behaviour |

## Decisions on the dossier's open questions (§18)

1. **Data boundary.** The Supervisor may ingest only the events in the taxonomy (S4), each schema-checked and shape-only. It is prohibited from receiving message or answer text, memory snippets, file paths, URLs, credentials and tool arguments.
2. **Deployment topology.** Local to one Butler installation, for one person. Nothing is shared between installations.
3. **Identity.**
   - The person is the only reviewer, authenticated with LocalAuthentication (Touch ID or the Mac password).
   - Butler.app signs approvals with an Ed25519 key kept in the Keychain.
   - The Supervisor has a separate service identity, `service:butler-supervisor`, and holds only the public key.
4. **Retention.**
   - Events: 180 days.
   - Reflections and findings: kept until superseded, plus 365 days.
   - Proposals, experiments, approvals, deployments and audit entries: kept indefinitely. Audit retention is human-owned.
5. **Storage encryption.** Evidence payloads are sealed with AES-GCM using a Keychain-held key. The file is mode 0600 in a 0700 directory. Backups are sealed with the same key.
6. **Experiment isolation.** Experiments run in-process with the FakeProvider over replay fixtures. They have no credentials, no product store and no network. Real-provider replay is a later wave with its own ADR.
7. **Evaluation ownership.** The repository owner controls golden sets and expected outcomes. A committed manifest pins them, and the verify gate checks it.
8. **Approval classes.** Listed in `policy.json`. In the first release every class needs one person's authenticated approval. Bundle changes that touch privacy or security fields are refused in-app and go to the repository.
9. **Observability.** Butler's own `runtime.call` and `turn.reflection` records are canonical. LangSmith is an optional developer view.
10. **Autonomy progression.** The modes are enabled in order. The person enables Experiment only after Reflect has run for at least 14 days with a 90% or higher evidence-completeness rate. Every further step needs a new ADR.
