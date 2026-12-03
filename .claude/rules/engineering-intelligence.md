---
paths:
  - "engineering-intelligence/**"
  - ".claude/hooks/**"
  - ".agents/hooks/**"
  - ".agents/memory/**"
  - ".githooks/**"
---

# Engineering memory and agent tooling

Before changing anything here, read `.agents/rules/engineering-intelligence.md`, `.agents/memory/butlers-memory.md` and `docs/engineering-intelligence/memory-hierarchy/README.md`. Never miss:
- Hooks stay stdlib-only and offline: they write the session journal and read the snapshot; only `butler-intel` reaches PostgreSQL.
- Hooks fail open; only the guard denies or asks, and never emits `allow`.
- Governance is enforced twice, in code and in the database. Never weaken a trigger, constraint or role to make a change pass.
- Test-first, with both store adapters: `cd engineering-intelligence && uv run --group dev pytest --cov`.
