---
title: Supervisor authority matrix
status: Proposed (awaiting human review; task P0.2)
date: 2026-12-02
---

# Supervisor authority matrix

`policy.json` holds this matrix in machine-readable form. Butler.app pins the policy's hash. If the policy on disk doesn't match the pinned hash, the Supervisor refuses to start.

## Modes and operations

Legend:
- **R** read
- **A** append (a new row or version, never an in-place edit)
- **P** propose
- **—** not allowed

| Operation | Observe | Reflect | Experiment | Governed improvement |
|---|---|---|---|---|
| Ingest shape-only events | A | A | A | A |
| Read supervisor memory, events and evidence | R | R | R | R |
| Write reflections, findings, supervisor memory | — | A | A | A |
| Call a model (`host.model.generate`, `supervise.*` profiles only) | — | ✓ (within the daily budget) | ✓ | ✓ |
| Create improvement proposals | — | P (status `proposed`) | P | P |
| Run experiments (fake provider, fixtures, in-process) | — | — | A | A |
| Request approval (show the review sheet) | — | — | — | P |
| Record an approval decision | — | — | — | — (only Swift, after LocalAuthentication) |
| Promote or stage a bundle | — | — | — | — (only Swift, with a valid signature) |
| Request a rollback when a guardrail is breached | — | — | — | P (Swift carries out the rollback that was authorised in advance) |
| Read product memory (`EncryptedStore`) | — | — | — | — |
| Write the repository, `policy.json`, `evals/`, the Keychain | — | — | — | — |
| Change guardrails, approval classes, retention | — | — | — | — |

## Approval classes

| Class | Examples | Approval | Experiment required | Rollback |
|---|---|---|---|---|
| `bundle.low` | Retrieval-plan tier order; per-tier quota; card on or off for a profile | One person, Touch ID, valid for 24 h | Yes | Authorised in advance |
| `bundle.routing` | Changing a profile's tier, or a tier's model order (only models already in the shipped table) | One person, Touch ID, valid for 24 h | Yes, with no regression in routing or latency | Authorised in advance |
| `bundle.prompt_select` | Choosing between prompt versions already shipped (for example `chat-v1` and `chat-v2`) | One person, Touch ID, valid for 24 h | Yes | Authorised in advance |
| `memory.lifecycle` | Superseding or expiring an approved lesson; reclassifying its tier | One person, Touch ID, showing the lesson text | No (deterministic) | Restoring the previous row |
| `repo.*` | New prompt text, new or changed agents or skills, schema, evaluation or architecture changes | Not promotable in-app; written as a report for the repository's review process | — | — |
| `refused` | Anything touching privacy, consent, credentials, sensitivity rules, guardrails, approval classes, audit retention or `policy.json` | Never through the Supervisor | — | — |

## Separation of duties

- The Supervisor proposes. Swift authenticates the person, signs and promotes.
- An approval binds `{proposalId, proposalVersion, diffHash, expiresAt}`. If any of these changes, the approval is stale.
- Swift refuses to promote unless the proposal has an experiment record with `result = passed` that names the same `diffHash`, and a rollback target exists.
- Later waves: an auditor may not be the only evaluator of its own proposal (P4.5).
