---
title: Supervisor memory — governed records and the three loops
status: built (Proposed in ADR-0027)
code: core/intelligence/supervisor/src/butler_supervisor/maintenance/, domain/{loops,lifecycle,links}.py
---

# Supervisor memory: governed records and the three loops

The Supervisor keeps its own memory in `supervisor.sqlite` (ADR-0020, ADR-0023). Since schema v2 that memory is managed the way engineering memory is:
- every record has a lifecycle;
- records are linked by type;
- nothing is edited, only appended or superseded;
- every change is audited;
- approved memory changes only after a person approves it.

It never touches product memory or engineering memory.

## Part 1: For people

### Three loops, each with its own period

Every time the Supervisor prunes (`maintain`), it first runs governed retention (events older than 180 days). Then it runs **only the loops that are due**:

| Loop | Period | What it does |
|---|---|---|
| **Fast** | every prune | Each finding becomes one *hypothesis* memory row. When the finding's status changes, the row's lifecycle follows. |
| **Session** | once per ended session (a new session reflection) | Links that session's reflection as evidence to the hypotheses it supports. Links S5's episodic rows to their reflection. |
| **Phase** | every 7 days from the first prune, or at a milestone | Expires overdue hypotheses. Links duplicates and contradictions. Drafts proposals for you to approve. |

Each run, skip or failure is kept in `loop_runs` with its reason and next due time. So `butler-supervisor loops` shows how each loop's period is playing out, and `butler-supervisor check` warns when prunes stop running.

### How a memory row lives

```
hypothesis:  open → investigating → supported ─┬→ promoted   (you approve; a semantic copy is created)
                               ↘ refuted ──────┴→ rejected   (you approve)
             any of these → expired (time), superseded (a duplicate merged), retired (you approve)
other rows:  active → superseded | retired | expired
```

Findings (S5) are diagnoses, and their status drives the hypothesis:

| Finding | Memory |
|---|---|
| identified | open |
| investigating | investigating |
| substantiated | supported |
| disputed | refuted |
| superseded | superseded |
| resolved | unchanged; the phase loop proposes retiring it |

### What needs you

The Supervisor never approves anything. In the phase loop it drafts `memory.lifecycle` proposals:
- **promote** a supported hypothesis;
- **retire** one whose finding was resolved;
- **merge** a duplicate.

You approve a proposal in Butler.app with Touch ID. Swift signs the decision. Before changing anything, the Supervisor checks:
- the signature, key and expiry;
- that the approval matches this exact proposal version and diff;
- that the memory hasn't changed since the proposal was drafted.

Refusals are audited too.

### Inspecting it

```sh
cd core/intelligence/supervisor
uv run butler-supervisor maintain [--milestone]   # a prune (dev store; refused on Butler.app's store)
uv run butler-supervisor loops                    # recent runs and each loop's next due time
uv run butler-supervisor check                    # integrity; exit 1 on errors
uv run python -m butler_supervisor.maintenance.evaluate   # the memory-loop eval (12 scenarios)
```

## Part 2: For agents

- **Where the code is:**
  - `domain/loops.py`: periods and `due_loops`;
  - `domain/lifecycle.py`: states, legal moves, governed states, the finding mapping and search exclusions;
  - `domain/links.py`: relations and allowed pairs;
  - `maintenance/`: `maintain`, `fast`, `session`, `phase`, `apply`, `check` and `evaluate`;
  - `storage/schema_v2.py` with migration `0002`, plus `storage/memory_links.py` and `storage/loop_runs.py`.
- **Never edit a row.** A change is a new revision through `RecordStore.save`. Links are append-only, and their ids are derived from content, so repeating a write is harmless.
- **Never move memory into a governed state** (promoted, rejected, retired) and never change promoted memory, except through `apply_approved`. `check` reports any governed state without an applied approval as an error.
- **The allowed link pairs exist twice**: in `domain/links.py` and in the `memory_link_pairs` seed of `schema_v2`. A test keeps them equal. Schema v2 is frozen: a change needs a new schema version and a new migration.
- **Search** (`storage/memory_search.search`) never returns refuted, rejected, expired, retired, superseded or promoted rows. A promoted hypothesis is searched through its semantic copy.
- **Loops are deterministic** and make no model calls. Model-written reflection is S5's job, and it feeds the loops through findings and reflections.
- **Changing a loop:** add an eval case to `evals/memory_loops.jsonl` first, then change the loop.
