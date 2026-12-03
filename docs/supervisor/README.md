# Butler Supervisor

The Supervisor is Butler's governed metacognition for its in-app AI. It observes how the AI works, reflects on it, diagnoses problems, proposes improvements and tests them. **The person decides** whether a change happens, and every change can be rolled back.

**Start with [SUPERVISOR.md](SUPERVISOR.md)**: how the Supervisor works, from per-turn reflection to observation, ingestion and what comes next.

| Document | Purpose | Task |
|---|---|---|
| [SUPERVISOR.md](SUPERVISOR.md) | How the Supervisor functions: layers, memory hierarchies, per-turn supervision, observation and ingestion (S4), roadmap | — |
| [CHARTER.md](CHARTER.md) | Mission, non-goals, prohibited actions, sovereign data, answers to the dossier's open questions | P0.1 |
| [AUTHORITY.md](AUTHORITY.md) + [policy.json](policy.json) | Modes, allowed operations, approval classes, guardrails, budgets | P0.2 |
| [THREAT-MODEL.md](THREAT-MODEL.md) | Trust boundaries, threats T1–T12 and their tests | P0.3 |
| [DATA-CLASSIFICATION.md](DATA-CLASSIFICATION.md) | Data classes, permitted and prohibited flows | P0.4 |
| [OWNERSHIP.md](OWNERSHIP.md) | Owner and source of truth for each artefact | P0.5 |
| [PROCESS-LOG.md](PROCESS-LOG.md) | Sovereign store tables and the OCEL 2.0 process log (S2) | P1, P2 |
| [TASKS.md](TASKS.md) | The full task decomposition (P0–P8), opening with a Butler mapping | — |
| [DOSSIER.md](DOSSIER.md) | Strategic rationale, opening with a Butler mapping | — |

Decisions: ADR-0020 (sovereign service and store), ADR-0021 (per-turn supervision, card, product memory tiers, lessons), ADR-0022 (behaviour bundles, approval, promotion, rollback), ADR-0023 (supervisor memory hierarchy). Build plan and status: `docs/llm-steps.md` → P8. Rules: `.agents/rules/supervisor.md`.
