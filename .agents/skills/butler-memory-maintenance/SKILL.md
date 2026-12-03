---
name: butler-memory-maintenance
description: >-
  Keep Butler's engineering memory true and in the right place. Walks Discovery →
  Classification → Verification → Destination → Consolidation → Report over what a
  session or phase learned and over existing memory: finds stale, contested,
  duplicated or misplaced knowledge and routes each item to its proper home (rule,
  ADR, skill, memory, agent memory, task). Use after a milestone, when
  `butler-intel check` reports findings, when retrieval shows ⚠ notes, or when asked
  to "tidy", "audit" or "consolidate" memory. Agents propose; only a person approves.
---

# Butler Memory Maintenance

Memory is useful only while it is true and lives where people and agents look for it. This skill is the routine for keeping it that way. It never approves, rejects or retires anything: those are human-only (`.claude/rules/memory-governance.md`).

## Composed tools
- **Checks:** `butler-intel check` (files + store) and `butler-intel check-files` (no database).
- **Write path:** `butler-memory-curation` (propose, supersede). **Decisions:** `butler-adr-lifecycle`.
- **Long horizon:** `butler-phase-review` (`consolidate --phase`). **Retrieval:** `butler-context-retrieval`.
- **Authority and conflict policy:** `docs/engineering-intelligence/memory-hierarchy/knowledge-architecture.md`.

## 1. Discovery
Collect what might need attention:
```bash
uv run --project engineering-intelligence butler-intel --json check
uv run --project engineering-intelligence butler-intel candidates --verbose      # undecided hypotheses
uv run --project engineering-intelligence butler-intel tasks                     # interrupted or stale work
uv run --project engineering-intelligence butler-intel retrieve "<area>" --context   # look for ⚠ notes
```
Add this session's decisions (`butler-intel decisions`) and anything you learned that is not yet recorded.

## 2. Classification
Give each item one memory type (`.agents/memory/butlers-memory.md`):

| It is… | Type |
|---|---|
| a constraint everyone must follow | normative (rule or ADR) |
| a repeatable how-to | procedural (skill) |
| a learned fact or pitfall | semantic (memory) |
| a guess not yet checked | hypothesis |
| unfinished work | task state |
| something that happened | episodic (already captured; don't copy it) |

## 3. Verification
Check each claim against the code before acting. Authority, highest first: accepted ADR → verified code and tests → approved docs → approved memory → hypothesis.
- If the code disagrees with memory, the code wins: propose a supersession with the commit or test as evidence.
- If the code disagrees with an accepted ADR, report it. Don't adopt the code as the rule; propose a fix or a superseding ADR.
- A contested item (evidence against it) needs investigation, not deletion: `butler-intel hypothesis investigate`.
Never resolve a contradiction silently: name both sources.

## 4. Destination
| Item | Goes to | How |
|---|---|---|
| mandatory instruction | `CLAUDE.md`, `.claude/rules/*` (path-scoped) | edit the file; it is mirrored into the normative register |
| decision with alternatives | ADR | `butler-adr-lifecycle` |
| repeatable procedure | `.agents/skills/<name>/SKILL.md` | new or updated skill |
| fact or pitfall for everyone | shared memory | `butler-intel propose` |
| fact or pitfall for one specialist | agent memory | `butler-intel propose --agent <name>` |
| guess | hypothesis | `propose`, then `hypothesis investigate` |
| unfinished work | task state | `butler-intel task` |

**Agent memory** is for specialist detail only, such as a SwiftPM quirk for `macos-engineer`. It is retrieved only with `--agent <name>`. Rules and decisions can never be agent-only (policy and database both refuse it), and a security invariant must never live only in memory: put it in a rule or ADR.

## 5. Consolidation
- Merge near-duplicates: supersede one key and retire the other (the person retires).
- Knowledge citing a superseded ADR: propose a revision that cites the current ADR.
- Decision knowledge with no accepted ADR: draft the ADR, or downgrade the item to a pattern.
- Stale normative register: `butler-intel normative sync`.
- At a milestone: `butler-intel consolidate --phase <M>`.

## 6. Report
End with a short list for the person:
- what you proposed (candidate ids), and what you recommend they approve, reject or retire, with a reason;
- contradictions you found and could not resolve;
- what `butler-intel check` still reports.

Record the routine itself: `butler-intel decide "memory maintenance: <summary>" --reason "<why>"`.

## Validation
- `butler-intel check` exits 0, or every remaining finding is listed in the report.
- No candidate holds secrets, personal data, raw code or transcript text (policy refuses secret-shaped text).
