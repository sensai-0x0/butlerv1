# AGENTS.md — `butler_supervisor`

This file applies to this directory and takes precedence over the root `AGENTS.md` here.

Status: **S2 (sovereign store and process log)**; see `docs/supervisor/PROCESS-LOG.md`. `storage/schema_v1.py` and `processlog/catalog_v1.py` are frozen: change them only through new versions and a new migration. Previously, S1: `butler_supervisor.domain` and `butler_supervisor.api.protocol` are the source of truth for `shared/schemas/supervisor/` (`uv run butler-supervisor-schemas --write`, checked by the verify gate). Storage, ingestion, reflection, experiments and governance come in S2–S7. Read these in order:
1. `docs/supervisor/CHARTER.md`, then `AUTHORITY.md` and `policy.json`
2. ADR-0020 to ADR-0023 in `docs/engineering-intelligence/adr/`
3. `.agents/rules/supervisor.md`
4. `docs/supervisor/TASKS.md` and `DOSSIER.md`. Read each one's Butler mapping first.

Ground rules once code exists:
- The Supervisor never reads product memory, never holds provider keys, and never approves or promotes anything.
- Ingestion is shape-only. History is append and supersede, never update or delete.
- `epistemic_status` is required on every finding and memory row.
- Only `butler_supervisor → butler_runtime` imports are allowed. Never import `butler_intelligence`.
- Use bun for any JavaScript and uv for Python. Tests are deterministic: use an injected clock and the fake provider, with no network.
