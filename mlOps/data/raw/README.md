# Context-Aware Agent: Canonical Schema v1 and Synthetic Dataset

## Package contents
- `schemas/`: JSON Schema Draft 2020-12 contracts for core canonical entities.
- `synthetic/`: Fictional developer ecosystem, source events, activities, sessions, workflow definitions and executions.
- `synthetic/ground_truth_labels.jsonl`: Evaluation labels. Keep separate from model input to avoid target leakage.

## Dataset profile
- 20 synthetic users, 4 organisations, 20 personal + 4 organisational workspaces.
- 8 teams, 60 projects, 10 integration types.
- 30-day event window; 15,000+ event observations.
- Workflow definitions, executions, actions and approval records.
- Synthetic content summaries only; no real personal data or actual source content.

## Canonical design principles
1. Canonical human identity is independent of provider identities.
2. Source-native identifiers are preserved alongside canonical identifiers.
3. Observations are distinct from inferred activities, sessions, patterns and confirmed workflows.
4. Workflow definitions are DAGs; executions are stateful instances.
5. Confidence does not grant permission. Authorization is evaluated separately through policy.
6. Tenant scope and content permissions travel with records.
7. Derived records retain provenance to source observations.
8. Raw content references are optional and governed by retention and access policies.

## Important implementation notes
- This is a v1 starter contract, not a complete production security specification.
- Validate event formats, tenant membership, identity mappings and policy decisions at ingestion and execution boundaries.
- Add provider-specific adapter contracts and integration capability manifests before production connectors.
- Use an idempotency key and an outbox/inbox pattern for reliable event delivery and action execution.
- Keep ground-truth labels out of discovery model inputs.
- `example.invalid` schema IDs are placeholders; replace with your controlled schema registry domain before publishing.

## Suggested next validation
1. Run JSON Schema validation on every generated event and entity.
2. Test idempotent replay and out-of-order event ingestion.
3. Test tenant isolation and personal-vs-organisation access boundaries.
4. Evaluate workflow discovery against held-out ground-truth labels.
5. Simulate approval rejection, timeout, retry and partial execution.
