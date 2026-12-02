---
title: Supervisor data classification
status: Proposed (awaiting human review; task P0.4)
date: 2026-12-02
---

# Supervisor data classification

| Class | Examples | Lives in | Supervisor access | Sensitivity |
|---|---|---|---|---|
| **Customer content** | Notes, conversations, answers, memory snippets, file paths, URLs, tool arguments | `EncryptedStore`, authorised folders | **None** | restricted |
| **Product memory** | Approved lessons, saved conversations, goals, routines, projects | `EncryptedStore` | **None** (only counts and enum tiers in events) | restricted |
| **Credentials and keys** | Provider keys, consent marker, the store key, the approval signing key | Keychain | **None**, except the supervisor store key handed over at startup | restricted |
| **Supervisory telemetry** | Shape-only events: profile, tier, model id, `promptVersion`, `bundleVersion`, latency, token counts, outcome and error codes, reflection enums, correction kinds | `supervisor.sqlite` `supervisor_events` | Append, read | internal |
| **Supervisory interpretation** | Reflections, findings, supervisor memory, proposals, experiment results | `supervisor.sqlite` | Append, version, read | internal (evidence payloads sealed: confidential) |
| **Governance records** | Approval decisions, deployment records, audit entries | `supervisor.sqlite`, signed by Swift | Read; append audit entries for its own actions | confidential |
| **Engineering artefacts** | Prompts, schemas, evals, ADRs, code | Repository | Read-only, through the shipped package and the CLI `audit architecture` | internal |
| **Evaluation data** | Golden sets, thresholds, manifest | `core/intelligence/evals/` | Read-only; hash-checked | internal (protected) |
| **Engineering memory** | `engineering-intelligence` knowledge | Repository (dev-time) | **None** (ADR-0003) | internal |

## Permitted flows

- Swift outbox → `supervisor.ingest`: supervisory telemetry only, schema-checked, through allow-list redaction.
- Supervisor → Swift `host.model.generate`: `supervise.*` profiles only, carrying shape-only evidence bundles and retrieved supervisor memory.
- Supervisor → Swift: proposals, review data and rollback requests, which Swift validates.
- Swift → Supervisor: approval and deployment records, signed.
- Supervisor → the person: sealed export or backup, written to a location the person chooses.
- Repository → CLI `audit architecture`: read-only.

## Prohibited flows

- Any customer content or product memory to the Supervisor.
- Any supervisory data into product memory, the worker LLMs' context, or `engineering-intelligence`. The worker LLMs are affected only through a promoted behaviour bundle.
- Any supervisory data to the network, except `supervise.*` model calls through the runtime behind cloud consent.
- Joining supervisor events to product records by id. Event ids are fresh UUIDs. Request and session ids are hashed with a key unique to the installation before they are ingested.
