# ADR-0028: mem_agent reviews Supervisor memory for value each phase epoch and edits it through amendment overlays

- **Status:** Accepted (Kalastra, 2026-12-03)
- **Date:** 2026-12-03
- **Deciders:** Kalastra

## Context

ADR-0027 gave the Supervisor governed memory and three periodic loops, all deterministic. The user asked that each phase epoch also use a memory agent to judge whether memories are valuable in that period and to edit them so they are functional, while keeping the original and storing the amendment. The Supervisor reaches models only through Butler.app (host.model.generate, supervise.* profiles, a shared daily budget).

## Decision

In the phase epoch, when Butler.app provides a host, the mem_agent reviews Supervisor memory touched in the window (new revisions or amendments). Normative mirrors are excluded. One supervise.memory_judge call (deep tier, Opus 5.5 high effort) scores value and says keep, amend, merge or retire. Up to three supervise.memory_edit calls (standard tier preferring Sonnet 5.5) draft amended text. Edits are amendment overlays: revisioned, sealed memory_amendments records (Alembic 0003) beside the untouched original. Agents and search read the original with its applied amendments on top. Confidence can only go down. Unapproved memory is amended at once. Approved memory (promoted or a promoted copy) gets a proposed amendment behind a memory_restructure proposal, applied only after a verified Touch ID approval. A memory judged worse than before its latest amendment has it withdrawn, or a withdrawal is proposed if the memory is approved. Retire and merge verdicts become proposals. Each call is budgeted before it is made; output is untrusted and dropped unless it parses exactly.

## Consequences

Pros: memory becomes clearer and more useful over time without losing the original or its sealed hash; every edit is attributable (models, prompt version, reason, value) and reversible; approved memory still never changes without the person. Cons: a third schema version; search composes the overlay; review quality depends on prompts in the runtime (memoryjudge/memoryedit families); no review happens without a host (CLI, dev).

## Alternatives considered

Rewrite memory as new revisions (rejected by the user in favour of keeping the original and storing the amendment). Amended copies kept live beside the original (rejected: doubles rows, harder to read). Running the review on every prune or session (rejected: budget; value is judged over a period). Reviewing product or engineering memory (rejected: the Supervisor never reads them, ADR-0020/0023/0027).
