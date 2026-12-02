# Architecture

- **Two surfaces, one brain.** `Butler.app` (`core/macos/`) owns planning, memory, consent, credentials, and tool execution. The Chrome MV3 extension (`core/chrome/workflow-mirror/`) is a thin capture-and-review surface. They talk only through `butler-bridge` (Native Messaging stdio → `0600` UID-verified `bridge.sock`). See `.agents/rules/{macos,chrome,bridge}.md`.
- **Contracts first.** `shared/schemas/*.schema.json` is canonical. Change the schema, then the Swift `Codable` and TS/Zod mirrors, in one change; run `butler-contracts`.
- **Recommender proposes; action runner disposes.** Rules and LLM adapters emit proposals. Every effect goes through `ToolRegistry` → `SafeValidator` → `ActionRunner` with typed args, approval for writes, idempotency keys, and rollback snapshots.
- **Core is platform-free.** `ButlerCore` and `src/core/` take an injected clock and filesystem, and they never import AppKit, SQLite, or `chrome.*`.
- **Generations invalidate stale async work.** Context changes bump a generation. Stale results may finish, but they can't render or act.
- **Scope guardrail.** Respect the active milestone. Don't add interfaces for Gen 3 capabilities (shell or task execution, PR or issue actions, sync) until asked. Cloud inference is allowed only through the product intelligence runtime behind its consent (ADR-0001 in `docs/adr/`, `.agents/rules/intelligence.md`).
- **Engineering intelligence is dev-time only.** `engineering-intelligence/` serves coding agents. It must never share storage or code paths with the product's learning store.
- **Product intelligence runtime proposes; Swift disposes.** `core/intelligence/` (`butler_runtime`) is a Python sidecar supervised by `Butler.app`. It never opens the encrypted store, never holds keys beyond one call, and never executes tools. It must never import or be imported by `butler_intelligence` (ADR-0003, ADR-0004 in `docs/adr/`).
- **The Supervisor observes and proposes; the person decides.** `butler_supervisor` (ADR-0007 to ADR-0010 in `docs/adr/`) owns only its sovereign `supervisor.sqlite`, receives shape-only events, never reads product memory, and changes Butler only through behaviour bundles that Swift promotes after Touch ID approval. See `.agents/rules/supervisor.md`.
- Record architecturally significant choices as ADRs via the `butler-adr-lifecycle` skill.
