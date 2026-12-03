---
title: Engineering Memory — phased implementation plan
status: in progress
branch: feat/engineering-memory
sources:
  - docs/engineering-intelligence/memory-hierarchy/engineering-memory.md (guide: knowledge architecture for Claude Code)
  - .agents/memory/butlers-memory.md (the six memory types and five dimensions)
  - .agents/memory/BUTLERS_MEMORY.md (agreed decisions and the database plan)
scope: engineering memory only (PostgreSQL `butler_intel`, coding agents). Product and Supervisor memory are out of scope except Phase 12 (documentation).
---

# Engineering Memory: phases

The guide describes engineering memory as an engineered knowledge system, not a pile of notes: six mechanisms with different authority (instructions, rules, memory, skills, agents, hooks), memory records with provenance, an explicit maintenance workflow, a conflict-resolution policy, deterministic integrity checks, and evaluations that prove memory helps. Butler already has a large part of this. Each phase below closes one gap, ends with green tests, and is committed separately.

## What Butler already has (from the guide's checklist)

| Guide element | Butler today |
|---|---|
| Concise root instructions | `CLAUDE.md`, `AGENTS.md` (pointer-style) |
| Rules | `.claude/rules/*`, `.agents/rules/*` (always loaded, not path-scoped) |
| Institutional knowledge | ADRs in `docs/engineering-intelligence/adr/`, architecture docs |
| Learned memory with provenance | Postgres `knowledge` with provenance, versions, supersession |
| Human-only promotion | governance policy, DB constraints and roles, guard |
| Skills | `.agents/skills/*` (curation, reflection, phase review, ADR lifecycle …) |
| Specialist agents | `.claude/agents/*` |
| Hooks | journal capture, snapshot retrieval, write/command guard, stop checks, branch policy |
| Evaluations | retrieval recall@k / MRR with regression gate |
| Working vs institutional memory | session journal vs approved knowledge; three loops (ADR-0013) |

## Gaps, as phases

### Phase 1 — Knowledge architecture and authority policy (docs + rules)
- `docs/engineering-intelligence/memory-hierarchy/knowledge-architecture.md`: Butler's six mechanisms mapped to real files; operational / institutional / execution knowledge; what belongs where.
- The **authority (confidence) hierarchy**: accepted ADR > verified code and tests > approved documentation > approved memory > hypothesis; and the **conflict policy** (accepted decisions beat historical observations; scoped rules win for their files; code shows what *is*, not what *should be*; superseded stays as history; unresolved contradictions are investigated, never silently reconciled).
- Add the policy to `.claude/rules/memory-governance.md`.
- Done when: docs merged, rules updated, no code change.

### Phase 2 — Path-scoped rules
- Give domain rules `paths:` frontmatter so they load only for matching files (engineering memory, hooks, Supervisor, Chrome, macOS), keeping always-loaded rules small.
- Done when: a test checks every rule file's frontmatter parses and every `paths` glob matches at least one tracked file.

### Phase 3 — Database foundation: core record + typed tables + typed links (UUIDs)
- Migration `0004`: `memory_records` (UUID primary key, `memory_type`, `scope`, `authority`, `lifecycle`, provenance, created/reviewed/expires), one detail table per type (`episodes`, `semantic_facts`, `procedures`, `norms`, `hypotheses`, `tasks`), and `memory_links` (UUID, from, to, `relation` ∈ evidence_for, evidence_against, derived_from, promoted_to, supersedes, depends_on, produced) with type-pair constraints.
- Backfill every existing row (experiences, reflections, candidates, knowledge, phase reviews) with stable UUIDs and links from existing evidence and provenance; nothing lost.
- Repository ports and both adapters; contract tests on both.
- **Open question:** keep the old tables read-only during the transition, or migrate and replace in one step.

### Phase 4 — Hypothesis lifecycle
- Statuses: open → investigating → supported | refuted → promoted | rejected; evidence for and against (links); verification method; recorded results.
- Candidates become hypotheses; promotion to semantic / procedural / normative still needs a named person (existing approve flow).
- CLI: `hypothesis investigate | support | refute | note-result`.

### Phase 5 — Task state in Postgres
- Tasks and subtasks, owner agent, status (active, blocked, done, abandoned), blockers, checkpoints, link to the episode they produce.
- Fed from the session journal by the flush worker; hooks stay offline. Done tasks expire; interrupted ones are marked abandoned, never silently promoted.

### Phase 6 — OCEL-ready episodes
- OCEL 2.0 tables (events, objects, event-object and object-object relations, UUIDs), projected from episodes in the same transaction; `butler-intel export-ocel` writes a standard OCEL 2.0 file for pm4py. Machine learning on it comes later.

### Phase 7 — Normative register (read-only mirror)
- `butler-intel normative sync` imports ADRs (number, title, status, dates, supersedes) and rule files into `norms`, linked to the components they govern. Rebuilt from the files; a trigger refuses edits from anything but the sync.

### Phase 8 — Retrieval with authority and conflict resolution
- Ranking respects the authority hierarchy; superseded items are never returned as current; conflicting records are surfaced together with an "investigate" note instead of one silently winning.

### Phase 9 — Memory integrity checks
- `butler-intel check`: no duplicate ids, no broken ADR references, nothing authoritative without an accepted source, no superseded item presented as current, no secrets, no unverified hypothesis promoted. Wired into the verify gate and a scoped hook.

### Phase 10 — Memory-maintenance skill and agent memory
- `.agents/skills/butler-memory-maintenance/`: Discovery → Classification → Verification → Destination (rule, ADR, skill, memory, agent docs, task) → Consolidation → Report.
- Agent-specific memory: records scoped to a specialist agent (`scope = agent:<name>`), never holding security invariants alone.

### Phase 11 — Memory evaluation suite
- Beyond recall/MRR: conflict resolution, staleness detection, provenance integrity and regression cases (the guide's `MemoryEvalCase`), as JSONL datasets with deterministic scoring and the existing regression gate.

### Phase 12 — Supervisor `AGENTS.md` (documentation)
- The Supervisor's role in the memory model, the three-domain separation, and its hypothesis lifecycle, in `core/intelligence/supervisor/AGENTS.md`. Coordinate with the session building the Supervisor; no schema change.

### Phase 13 — ADR, docs and retirement
- ADR for the reshaped schema; update `memory-hierarchy/README.md` and `butlers-memory.md` §6 ("where each type lives"); retire the old tables per the Phase 3 answer.

## Progress
| Phase | Status | Commit |
|---|---|---|
| 1 | done: knowledge-architecture.md, authority + conflict policy in memory-governance rule, guide copied into the repo | see git log |
| 2 | done: six path-scoped rules (chrome, macos, bridge, intelligence-runtime, supervisor, engineering-intelligence) pointing to `.agents/rules/*`; test enforces valid frontmatter, real paths and coverage | see git log |
| 3 | done: migration 0004 (`memory_records` with UUIDs; `episodes`, `hypotheses`, `semantic_facts`, `procedures`, `norms`; `knowledge_keys`; typed `memory_links` with DB-enforced type pairs; authority kept in step by triggers; old names are read-only views). Decided: replace + compatibility views. Application writes evidence, promotion, supersession and derivation links. | see git log |
| 4 | done: migration 0005; statuses open(`pending`) → investigating → supported / refuted → promoted(`approved`) / rejected, transition table identical in Python and SQL; refuted can never be promoted; agents may investigate, attach evidence for/against, support, refute and record results; only reviewers decide (DB role check); append-only `hypothesis_notes`; `butler-intel hypothesis …`; review queue defaults to all undecided. Docs in Phase 13. | see git log |
| 5 | done: migration 0006 `tasks` (task_state records); `butler-intel task start|block|resume|checkpoint|done|abandon` + `tasks` (journal only); flush folds events idempotently (via `produced` links), ended sessions mark open tasks `interrupted`, untouched 14 days → `abandoned`, finished tasks expire after 30 days; snapshot v2 carries unfinished tasks and SessionStart offers to resume them. | see git log |
| 6 | done: pure OCEL 2.0 projection (`domain/ocel.py`: episodes → events; sessions, tools, files, test suites, tasks, decisions, hypotheses, knowledge → objects; deterministic UUIDs); `butler-intel export-ocel` writes the standard SQLite layout (pm4py-readable, 0600); migration 0007 Postgres views give the same projection for SQL, checked equal by a test. ML on the log is later work. | see git log |
| 7 | done: migration 0008 `normative_sources` (each ADR and rule file a normative record; authority follows ADR status; vanished files marked `removed`, never deleted); read-only trigger allows writes only inside `butler-intel normative sync` (a guard rail, not a lock); ADR `Supersedes:` becomes a `supersedes` link; duplicate ADR numbers reported; `init` syncs; manual otherwise (worktrees share one DB). | see git log |
| 8 | done: accepted ADRs and in-force rules matching the query (and rule path scopes) are listed first as pointers to the file; proposed/superseded/removed never shown as guidance; knowledge carries ⚠ notes when contested (evidence against), under review (a revision pending), or citing a superseded ADR; snapshot v3 carries norms and notes so hooks show exactly what the CLI shows. | see git log |
| 9 | done: `butler-intel check-files` (stdlib: duplicate ADR numbers, broken ADR references) and `check` (adds a stale register, knowledge citing a superseded ADR, decisions without an accepted ADR, unapproved promotions, secrets anywhere in memory, near-duplicates, invalid snapshot); errors exit 2; file checks in the verify gate (`memory-integrity`, passing on this repo) and in the Stop hook after ADR/rule/memory-doc edits. | see git log |
| 10 | done: skill `butler-memory-maintenance` (Discovery → Classification → Verification → Destination → Consolidation → Report). Agent memory is a dedicated `agent` field/column (not `scope = agent:<name>`: scope stays path prefixes), retrieved only with `--agent <name>`; rules and decisions refused as agent-only in policy and by DB CHECKs; immutable once written; carried through supersession and the snapshot (hooks = main session, shared only). Migration 0009. | see git log |
| 11 | done: `butler-intel eval-memory` scores what agents actually see (same code as hook context) on required_recall, forbidden_clean (no proposed/superseded source or stale key shown), conflict_detection (expected ⚠ notes) and provenance_integrity; categories retrieval/authority/conflict/staleness/provenance/regression; fails on thresholds, any failed regression case, or a >0.05 drop vs the previous run (stored as `memory:<dataset>`). `evals/memory.jsonl` (11 cases on this repo's ADRs) passes on any synced store, enforced by a test. | see git log |
| 12 | done: appended "The Supervisor's role in Butler's memory" to `core/intelligence/supervisor/AGENTS.md` (three-domain table, boundaries, the six types with the rules `SupervisorMemoryRecord` enforces, hypothesis lifecycle, where engineering lessons about it go). Existing content by the Supervisor session left untouched; no schema change. | see git log |
| 13 | done: ADR-0026 (Proposed; awaiting a person's acceptance) records the typed schema, links, authority-first retrieval, agent memory, checks and eval. Migration 0010 retires the compatibility views (`experiences`, `candidates`, `knowledge`); nothing in the package read them. Docs updated: package README (tiers, commands), memory-hierarchy README (inspecting, what agents receive, commands), `butlers-memory.md` §6, `.agents/rules/engineering-intelligence.md` §5, `CLAUDE.md`. | see git log |
