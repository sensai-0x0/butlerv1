# butler-supervisor

Butler's Supervisor provides governed metacognition for Butler's in-app AI. It observes how the AI performs, reflects on it, diagnoses problems, proposes improvements and runs experiments on them. The person decides which changes take effect.

- Constitution: `docs/supervisor/CHARTER.md`, `AUTHORITY.md`, `policy.json`
- Decisions: ADR-0007 to ADR-0010
- Rules: `.agents/rules/supervisor.md`

Status: **S2**: sovereign store (`butler_supervisor.storage`), OCEL 2.0 process log (`butler_supervisor.processlog`), `butler-supervisor` CLI (status, doctor, audit-verify, backup, restore, ingest, export-ocel). S1: The domain models in `butler_supervisor.domain` are the source of truth for `shared/schemas/supervisor/*.schema.json`. The storage layer (S2), ingestion (S4), reflection (S5), experiments (S6) and governance (S7) come next.

```sh
uv sync --group dev
uv run --group dev pytest --cov            # 80% gate
uv run --group dev ruff check src tests
uv run butler-supervisor-schemas --check   # committed schemas == models
uv run butler-supervisor-schemas --write   # regenerate after changing a model
```
