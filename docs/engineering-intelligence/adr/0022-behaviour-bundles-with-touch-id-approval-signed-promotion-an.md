# ADR-0022: Behaviour bundles with Touch ID approval, signed promotion and pre-authorised rollback

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The Supervisor needs a way to change how Butler's in-app AI works that is versioned, testable, approvable and reversible, without letting it rewrite prompts or code on its own.

## Decision

A BehaviourBundle is canonical JSON holding model profiles and tiers (only models already in the shipped table), the retrieval plan, the prompt-version map (only shipped versions), supervision defaults and guardrails; bundleVersion is its sha256 and is stamped on every model response and trace. The runtime loads the active bundle with --bundle (superset of --profiles). Promotable in-app classes and rules live in docs/supervisor/policy.json (human-owned; Butler.app pins its hash). Approval: Butler.app shows a review sheet, authenticates the person with LocalAuthentication (Touch ID or Mac password), and signs {proposalId, proposalVersion, diffHash, expiresAt} with an Ed25519 key kept in the Keychain; the Supervisor holds only the public key. Promotion (Swift only) requires a valid unexpired signature over the same diff hash, a passed experiment for that diff and a rollback target; it writes bundles/<sha256>.json (0600), restarts the runtime and records a DeploymentRecord. Guardrails are fixed at approval; on a breach the Supervisor may request, and Swift performs, rollback to the recorded previous bundle. New prompt text, agents, skills, schema, evaluation and architecture changes are repository reports, never in-app changes.

## Consequences

Butler gains a versioned, auditable control surface for routing and retrieval. Every observation is attributable to a bundle. Bundles cannot touch privacy, consent, credentials, sensitivity rules, guardrails or the policy.

## Alternatives considered

LLM-written prompt overlays promoted in-app (rejected by the product owner: injection and drift surface); confirmation click without re-authentication (rejected: weak against UI automation); promotion from the CLI (rejected: identity is the person at the Mac).
