---
title: Supervisor memory — governed records and the three loops
status: built (Accepted: ADR-0027 and ADR-0028)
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
| **Phase** | every 7 days from the first prune, or at a milestone | Expires overdue hypotheses. Links duplicates and contradictions. Drafts proposals for you to approve. With Butler.app as host, the **mem_agent** also reviews memory for value (below). |

Each run, skip or failure is kept in `loop_runs` with its reason and next due time. So `butler-supervisor loops` shows how each loop's period is playing out, and `butler-supervisor check` warns when prunes stop running.

### The mem_agent: is this memory worth keeping, and is it usable? (ADR-0028)

In each phase epoch, when Butler.app runs the prune, the mem_agent reviews the Supervisor memory that changed in that period (new revisions or new amendments):
- **Opus 5.5 judges** (`supervise.memory_judge`, deep tier). It gives each memory a value score and a verdict: keep, amend, merge or retire.
- **Sonnet 5.5 edits** (`supervise.memory_edit`, standard tier preferring Sonnet). It rewrites the title or summary of memories judged "amend" (at most 3 per epoch).

Edits are **amendments**. The original memory is never changed, and its sealed hash stays valid. Each amendment records:
- the new text;
- the reason;
- the value before and the value expected after;
- which models and prompt versions wrote it (for example `memoryjudge-v1+memoryedit-v1`).

An amendment's id is the hash of what it changes, so a Touch ID approval of the id is an approval of that exact text; if the text no longer matches, applying it is refused. A memory gets at most one live amendment per epoch, so a phase loop rerun after a crash doesn't stack a second one.

Agents and search read the original with its applied amendments on top. An amendment can only lower confidence, never raise it.

| Memory | What happens to an amendment |
|---|---|
| Not yet approved (hypotheses, the Supervisor's own rows) | Applied at once. If the next epoch judges the memory worse than before, the amendment is withdrawn and the original is read again. |
| Approved (promoted, or a promoted copy) | Waits as a proposal. You approve it in Butler.app with Touch ID, and only then is it applied. A withdrawal is proposed the same way. |

"Retire" and "merge" verdicts become proposals for you. Each model call is recorded against the Supervisor's daily budget (20) before it is made. Output that doesn't parse exactly is dropped and changes nothing. Without Butler.app (the CLI, development), no model is called and the epoch stays deterministic.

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

### When Butler.app prunes

Butler.app asks for a prune (`supervisor.maintain`) once a day, from the Supervisor's delivery loop, and remembers the last successful run across relaunches. It does so only when autonomy is reflect or above, the modes that may write supervisor memory and serve the memory agent's model calls; in observe mode nothing is pruned. If the prune is refused or fails, including the retryable conflict while one is already running, Butler.app waits an hour before asking again. Butler.app reads the report strictly: at most three loops, known loop names and statuses, and non-negative counts.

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
- **Search** (`storage/memory_search.search`) never returns refuted, rejected, expired, retired, superseded or promoted rows. A promoted hypothesis is searched through its semantic copy. Search matches applied amendment text too, and always returns the effective (amended) view.
- **mem_agent** (`maintenance/mem_agent.py`, `domain/amendments.py`, `storage/amendments.py`, schema v3):
  - Never change memory text except through an amendment.
  - Never apply an amendment to approved memory yourself: `apply_approved` does that after a verified approval.
  - Count every model call through the shared budget before making it.
  - To change a prompt, add `memoryjudge-v2.md` or `memoryedit-v2.md` in the runtime; don't edit v1.
- **Loops are deterministic** and make no model calls. Model-written reflection is S5's job, and it feeds the loops through findings and reflections.
- **Changing a loop:** add an eval case to `evals/memory_loops.jsonl` first, then change the loop.
