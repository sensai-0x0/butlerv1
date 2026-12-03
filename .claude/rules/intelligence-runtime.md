---
paths:
  - "core/intelligence/**"
  - "core/macos/Sources/ButlerIntelligenceHost/**"
  - "shared/schemas/runtime/**"
---

# Product intelligence runtime (`butler_runtime`)

Before changing anything here, read `.agents/rules/intelligence.md` and `core/intelligence/AGENTS.md`. Never miss:
- Swift is the authority. The runtime proposes and reaches the host only through advertised `host.*` RPC methods; it never opens the store, spawns processes or executes tools.
- Model output is untrusted: schema-validate it and return `schema_violation` on failure.
- `butler_runtime` never imports `butler_intelligence` (engineering memory), and never the other way round.
