# ADR-0012: Agent autonomy grows by capability, behind explicit approval boundaries

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_
- **Related:** ADR-0008 (Guided Goals: blueprints are data, the state machine decides), ADR-0011 (engineering memory roles)

## Context

Butler runs two kinds of agents: product agents that act for the user inside Butler.app, and engineering agents (Claude Code and subagents) that build Butler. Both need a clear answer to "what may this agent do without asking?". Today the answer is spread across `ToolRegistry`'s six-step gate, the never-do list in governance.md, and the engineering-intelligence rule that only a named human approves knowledge. ADR-0011 added database roles for the engineering store, and ADR-0008 routes goal tasks through validated capabilities.

## Decision

- **Capability-based routing.** Work goes to the agent or tool registered for the required capability (typed metadata, risk class), not to whichever agent is active.
- **Agents act only within granted permissions.** A capability is granted explicitly and can be revoked. Unregistered tools and the never-do prefixes are refused outright.
- **Autonomy is gradual and per capability.** Reads run freely. Writes and external effects need approval, idempotency keys and rollback snapshots. A capability moves to a less supervised level only with an ADR, evaluation evidence, and a test that fails if the boundary regresses.
- **Permanent knowledge promotion always needs a named human.** Enforced in `governance/policy.py`, in the `approvals` CHECK constraint, and by the `butler_intel_agent` role, which cannot insert approvals or write knowledge.
- **Evaluation gates autonomy.** Golden datasets, deterministic tests and model-based evaluation; baselines may not be lowered to hide a regression.

## Consequences

- Every new tool or capability must declare its risk class and approval rule when registered.
- Raising an agent's autonomy is a reviewed decision with evidence, not a configuration flip.
- The engineering store can be shared with agents without trusting their code: the database refuses an agent-role approval even if a script bypasses the CLI (`tests/test_postgres_store.py::test_agent_role_can_propose_but_never_approve`).

## Alternatives considered

- **Unrestricted agent access with after-the-fact review.** Fast, but a single bad action can be irreversible. Rejected.
- **Per-agent allow-lists instead of capabilities.** Duplicates rules across agents and drifts. Rejected.
