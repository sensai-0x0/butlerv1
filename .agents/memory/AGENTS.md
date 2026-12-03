# Butler memory (`.agents/memory/`)

The conceptual model for everything Butler remembers. Read [`butlers-memory.md`](butlers-memory.md) before designing, changing or reading any memory store, then [`BUTLERS_MEMORY.md`](BUTLERS_MEMORY.md) for the decisions taken on it: who owns which memory, the storage choices, and the agreed Engineering Memory plan with its open questions.

## What it covers
- **The six memory types:** episodic, semantic, procedural, normative, hypothesis and task state. They are kinds of knowledge with different purposes, lifetimes and trust, not tables or databases.
- **Memory hierarchy vs Supervisor authority:** the Supervisor governs how memory *improves* and proposes changes; it does not own memory or rewrite it.
- **Five independent dimensions** for every record: type, storage tier, lifecycle, authority and scope.
- **Three domains** that never share storage: product memory (the person's, in Butler.app), engineering memory (the coding agents', in PostgreSQL), and Supervisor memory (`supervisor.sqlite`).
- **Where each type lives today**, and the known gaps per domain.

## Rules for this folder
- `butlers-memory.md` is an **instruction artefact**, not memory. Change it only by a human-reviewed commit, never as a side effect of agent work.
- When a store's design changes, update the "Where each type lives today" table in the same change.
- A decision that changes the model itself (a new type, a new domain, a different authority rule) needs an ADR in `docs/engineering-intelligence/adr/`.

## Where the implementations are
| Domain | Code | How it is documented |
|---|---|---|
| Engineering memory | `engineering-intelligence/` | `docs/engineering-intelligence/memory-hierarchy/README.md`, ADR-0011, ADR-0013 |
| Supervisor memory | `core/intelligence/supervisor/` | `.agents/rules/supervisor.md`, ADR-0020 to ADR-0023 |
| Product memory | `core/macos/` (Butler.app) | `docs/engineering-intelligence/memory-model.md`, ADR-0006, ADR-0021 |
