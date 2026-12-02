# Retrieval

How Butler gets the context it needs to name a workflow or prepare a change, and the limits on what it may fetch. Butler retrieves narrowly and on purpose: the least context that answers the question, from a source the user granted, at a moment the user caused.

## What Butler retrieves today

| Source | Trigger | What comes back | Guard |
|---|---|---|---|
| Active tab's place | Tab switch, window focus, page load | Site name + structural path (`toPlace`, `normalizePath`) | Chrome reveals URLs only for granted origins (no `tabs` permission); everything else becomes "Another site". Incognito skipped. |
| Clicked control | A click on a granted site, only while building | The control's kind ("button", "link") | Never text or values; password and hidden inputs return nothing. |
| Workflow name for a run | Every view of the trail | Recognizer class, name, confidence | Bundled model, local inference; shown only at ≥ 0.85 confidence with ≥ 2 distinct sites. |
| Meeting note | User opens a note or pastes one | Note text | `SafeValidator`: canonical `realpath` containment in an authorised folder, no traversal, no symlink escape. |
| Structured facts from the note | User presses **Prepare update** | Decisions, risks, actions, owner, dates, each with its source line and quote | LLM output is decoded into a typed `StructuredMeetingExtraction` and must have complete source traceability. |
| Project record | Same, after extraction | Live schema (`describe_schema`), then the matching record | Schema inspection is a precondition for any write; the diff is against the live record. |
| Saved workflows | Opening the Mac panel | The library | Local, encrypted. |

## Rules for any retrieval

1. **Caused by the user or by structure, never by content.** A tab switch or an explicit action may trigger retrieval. Typing, selection changes and IME composition never do; nothing runs on the keystroke path.
2. **Scoped by a grant.** Every source has a grant the user can see and revoke: a site permission, a chosen folder, a saved key.
3. **Least context.** Fetch the structure before the content, and the record before the database. Pass a model only what the step needs.
4. **Cited.** Anything retrieved and shown as a fact carries where it came from (line and quote for notes, record id for the database). The review screen shows it under **Where this came from**.
5. **Fresh at the point of use.** Writes re-read the schema immediately before writing, and the action runner revalidates paths after every `await`. Candidates expire after 2 minutes and generations invalidate stale work.
6. **Bounded in time.** Evaluation has a 750 ms deadline; past it, Butler shows nothing rather than something late.
7. **Local first.** Inference that can run locally does (the recognizer, the rules-based drafter). Remote LLM calls happen only with the user's key and only for the review flow.

## Ranking

When several things could be suggested, Butler shows one. Today the order is: an active Mac candidate (meeting note ready), then the live Chrome run, then earlier runs by recency. The architecture guide's Gen 1/Gen 2 rule (related test beats usual next; the same target shows once) applies when those rules are built.

## Not built, and how to build it

| Capability | Status | Requirements before building |
|---|---|---|
| Habit-based "usual next" retrieval | Model exported (`mlOps/artifacts/next-step.json`), not wired | Mac-side `observed_transitions` writes ([memory-model.md](memory-model.md#known-gaps)) and the Gen 2 thresholds. |
| Selection capture from Chrome | The Mac accepts `selectionText` in `context_event`; Chrome never sends it | An explicit user gesture (`activeTab`), never drag-select, and a typed `context_event` payload in `shared/bridge/`. |
| Search across saved workflows or notes | Not built | Local index only; results cite their source; covered by the learning consent if built from observed data. |
| Embeddings or semantic search | Not built | An ADR covering where vectors live, how they are purged on revocation, and why structured retrieval is not enough. |
| IDE and harness context (VS Code, Claude Code) | Specified in the architecture guide, not built | The same rules: structural, explicit, cited, bounded. |
