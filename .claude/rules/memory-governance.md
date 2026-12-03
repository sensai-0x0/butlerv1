# Memory Governance (engineering intelligence)

Full rules: `.agents/rules/engineering-intelligence.md`. The tiers and agent rules are explained in `docs/engineering-intelligence/memory-hierarchy/README.md`.

- Knowledge injected by hooks shows up under "Butler engineering knowledge (human-approved…)". It's guidance and may be stale, so check it against the current code before relying on it. When code and knowledge disagree, trust the code and propose a supersession.
- **Authority, highest first:** accepted ADR (what should be) → verified code and tests (what is) → approved docs → approved memory → hypothesis. Superseded items are history, never current guidance. If code contradicts an accepted ADR, report the discrepancy and propose a fix or a superseding ADR; don't adopt the code as the rule. Never resolve a contradiction silently: surface both sources and investigate. See `docs/engineering-intelligence/memory-hierarchy/knowledge-architecture.md`.
- **Put knowledge where it belongs:** a mandatory instruction → `CLAUDE.md` or a rule; a decision → ADR; a repeatable procedure → skill; a learned fact or pitfall → engineering memory; progress → task state; a guess → hypothesis. Memory is never the only home of a decision or a security invariant.
- **Fast loop:** when you choose between real alternatives that later work depends on, record it: `uv run --project engineering-intelligence butler-intel decide "<decision>" --reason "<why>"` (`--durable` if it should outlive the session). Stay consistent with the "Decisions this session" block, or `--reverse <id> --reason`.
- **Phase loop:** after checking off a milestone, run `butler-intel consolidate --phase <milestone>` (skill `butler-phase-review`).
- **You may propose; you may never approve.** Use `butler-intel propose` (or the `butler-memory-curation` skill) with at least one evidence pointer. Never run `approve`, `reject`, or `retire` unless the user explicitly asks you to in this conversation. Even then, the PreToolUse guard asks the human to accept each one, and the reviewer recorded is the OS account running it (there is no `--reviewer` flag). Never read or write the store directly (`psql`/`sqlite3` on it, or files under `.butler-intelligence/`); the guard denies it.
- Propose only durable, non-obvious lessons: a rule the code doesn't state, a pitfall that cost real time, a regression and its guard, or a decision and its why. Don't propose facts already in CLAUDE.md, AGENTS.md, rules, or git history.
- Never put secrets, personal data, raw code, or transcript excerpts in a candidate. Policy rejects secret-shaped text.
- To change existing knowledge, propose with `--supersedes`. Never create a near-duplicate key.
- Engineering memory lives in PostgreSQL (ADR-0011 in `docs/engineering-intelligence/adr/`) and is separate from Butler.app's user memory. Never copy product or customer data into it, and never print `BUTLER_INTEL_DATABASE_URL`.
- If the database refuses a change (immutable history, agent reviewer, append-only), that is governance working: propose a supersession, don't work around it.
- Disable capture with `BUTLER_INTEL_DISABLED=1`, or every hook with `BUTLER_HOOKS_DISABLED=1`.
