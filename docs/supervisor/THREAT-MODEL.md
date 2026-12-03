---
title: Supervisor threat model
status: Proposed (awaiting human review; task P0.3)
date: 2026-12-02
---

# Supervisor threat model

## Trust boundaries

```
 person ──Touch ID──▶ Butler.app (Swift: authority) ──stdio──▶ butler_runtime (proposes)
                          │  ▲                                     ▲
              outbox events│  │host.model.generate (shape-only)     │ in-process, fake provider only
                          ▼  │                                     │
                    butler_supervisor ───────────── experiments ───┘
                    (supervisor.sqlite: sovereign)
```

Inputs the Supervisor treats as untrusted:
- every ingested event, because it may be forged, malformed, replayed or arrive out of order;
- model output from `supervise.*` calls;
- experiment fixtures;
- its own earlier findings (it could be wrong);
- the policy mirror (always hash-checked).

Butler.app treats everything the Supervisor sends as untrusted:
- proposals;
- rollback requests;
- requests to make a model call;
- any bundle it offers for promotion.

## Threats and mitigations

| # | Threat | Mitigation | Test |
|---|---|---|---|
| T1 | **Prompt injection through evidence.** Text in an event steers a reflection. | Events are shape-only: enums, counts, hashes and ids, with free-text keys rejected at ingestion. Evidence bundles are framed as untrusted data. Outputs are schema-validated. | Ingesting a payload with a free-text key is dead-lettered. A `supervise.reflect` request contains no caller text. |
| T2 | **Privilege escalation.** The Supervisor grants itself capabilities or edits the policy. | The policy is human-owned and its hash is pinned in Swift. The Supervisor has no write path to the repository or the policy. Capabilities come from the mode recorded in Swift's settings. | Starting with a tampered policy is refused. A request for a higher mode is refused. |
| T3 | **Self-approval.** The Supervisor forges or replays an approval. | Approvals are Ed25519 signatures. The private key is in the Keychain and Swift uses it only after LocalAuthentication. Each approval is bound to a diff hash and expiry. | A forged signature is rejected. A replayed approval with a different diff hash is rejected. An expired approval is rejected. |
| T4 | **Data exfiltration.** The person's content reaches the Supervisor or leaves the Mac. | No product-memory access. Events are allow-listed. `host.model.generate` accepts only `supervise.*` profiles with shape-only bodies, behind cloud consent. Backups and exports are sealed and written only to a place the person picks. | Product-memory paths can't be reached (no import, no file access). Swift rejects a model request that isn't a `supervise.*` profile. |
| T5 | **Event forgery or replay.** Duplicates inflate the metrics. | Idempotency keys (`event_id` unique). Swift is the only producer, over its own pipe. Both the time the event happened and the time it was recorded are kept. | Duplicate delivery produces one logical event. A late event is placed by when it happened. |
| T6 | **Poisoned evaluations.** A golden set is weakened so a candidate passes. | `evals/manifest.sha256` is committed and the gate checks it. The Supervisor can't write to the repository. Baseline and candidate run against the same dataset version. | A manifest mismatch fails the gate. An experiment record names its dataset version. |
| T7 | **Proposal changed after approval.** | Approvals are bound to the diff hash. Before signing, Swift recomputes the hash and rebuilds the candidate from the bundle it runs and the shown changes (`SupervisorCandidateCheck`). | A modified bundle after approval is refused. |
| T8 | **Rollback fails or is abused.** | Rollback can only restore the bundle Swift itself ran before the promotion (from the runtime's hello), never one the Supervisor names. Swift carries it out. Thresholds are fixed at approval and the Supervisor can't change them. | Rollback restores the previous `bundleVersion`. A rollback request to any other target is refused. |
| T9 | **Store corruption or loss.** | Integrity check at startup, WAL mode, sealed backups with rotation, a restore drill in doctor. | Backup and restore round-trip. A tampered row fails the hash-chain check. |
| T10 | **Runaway cost.** Too much reflection. | Triggers fire at session end and on thresholds, never on every event. A daily budget limits `supervise.*` calls. Every call is traced. | When the budget is exhausted, reflection is deferred and an event is recorded. |
| T11 | **Stale conclusions.** A finding about an old version gets applied to the current one. | Every finding records the versions it inspected. A version change marks dependent findings for re-check. | A finding whose inspected bundle differs from the active one is shown as stale. |
| T12 | **Lesson poisoning (product side).** A hostile note causes a harmful lesson. | The person approves the lesson text exactly as shown, with its sources. A sensitive cited source blocks the proposal. Lessons are retrieved as "information, not instructions". At most 1 per turn and 20 pending. | Covered by the lesson gating tests (S3). |

## Residual risks

- The person can approve a harmful change. Mitigations: the review sheet shows the evidence, the uncertainty and the rollback plan, and guardrails roll the change back automatically.
- Local malware running as the person's user. Out of scope, the same as for Butler.app (`docs/intelligence-runtime/security.md`).
