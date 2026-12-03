# ADR-0022: Behaviour bundles with Touch ID approval, signed promotion and pre-authorised rollback

- **Status:** Proposed
- **Date:** 2026-12-02
- **Revised:** 2026-12-03, to match the code as built (still Proposed)
- **Deciders:** _pending human review_

## Context

The Supervisor needs a way to change how Butler's in-app AI works that is versioned, testable, approvable and reversible, without letting it rewrite prompts or code on its own.

## Decision

A BehaviourBundle is canonical JSON holding model profiles and tiers (only models already in the shipped table), the retrieval plan, the prompt-version map (only shipped versions), supervision defaults and guardrails; bundleVersion is its sha256 and is stamped on every model response and trace. The runtime loads the active bundle with --bundle (superset of --profiles). Promotable in-app classes and rules live in docs/supervisor/policy.json (human-owned; Butler.app pins its hash). Approval: Butler.app shows a review sheet, authenticates the person with LocalAuthentication (Touch ID or Mac password), and signs the whole ApprovalDecision except the signature (proposal id and version, approval class, diff hash, decision, reviewer, decided and expiry times, authentication reference, signing key id and workspace; canonical JSON) with an Ed25519 key kept in the Keychain. The Supervisor holds only the public key (`signing_key_id` = SHA-256 of the raw key) and verifies the decision when it is recorded and again before applying anything, including policy's approval lifetime for the class. Promotion (Swift only) requires a valid unexpired signature over the same diff hash, a passed experiment for that diff and a rollback target; it writes bundles/<sha256>.json (0600), restarts the runtime and records a DeploymentRecord. Guardrails are fixed at approval; on a breach the Supervisor may request, and Swift performs, rollback to the recorded previous bundle. New prompt text, agents, skills, schema, evaluation and architecture changes are repository reports, never in-app changes.

## Consequences

Butler gains a versioned, auditable control surface for routing and retrieval. Every observation is attributable to a bundle. Bundles cannot touch privacy, consent, credentials, sensitivity rules, guardrails or the policy.

## Alternatives considered

LLM-written prompt overlays promoted in-app (rejected by the product owner: injection and drift surface); confirmation click without re-authentication (rejected: weak against UI automation); promotion from the CLI (rejected: identity is the person at the Mac).

## Implementation notes (2026-12-03)

Refinements made after S9, within this decision:
- **Guardrails fixed at approval.** When an approval is recorded, the policy's guardrails for its class are copied into `approval_guardrails` (store migration 0004). Monitoring reads that copy, so a later policy can't move a running change's guardrails. Decisions recorded before 0004 fall back to the current policy.
- **Scope by class.** `bundle.low` may change the retrieval plan and raise supervision levels (never lower them). `bundle.routing` may change a profile's tier and the tier table, using shipped models only. `bundle.prompt_select` may choose among shipped prompt versions. Nothing may change guardrails, the `supervise.*` profiles, output-token limits, or the profile set. This is checked when a proposal is drafted, when a promotion is recorded, and by Swift before it signs. The runtime also refuses unshipped models and changed `supervise.*` profiles.
- **Binding.** The signed payload also includes the workspace (`workspace_id`). A proposal's version rises with each review round, so an approval or experiment from an earlier round no longer counts.
- **Stacked changes.** A candidate starts from the bundle Butler runs now. No bundle change is drafted while another is still being monitored. Only the latest promotion can be rolled back.
- **Rollback with the Supervisor off.** Butler restores the previous bundle at once and reports the rollback when the Supervisor is back. No new change is decided until the Supervisor has been told.

