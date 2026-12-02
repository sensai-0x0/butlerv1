---
title: Supervisor process log and sovereign store
status: Implemented in S2 (ADR-0020, ADR-0023)
date: 2026-12-03
---

# Supervisor process log and sovereign store

The Supervisor's store, `supervisor.sqlite`, has two layers that are written in the **same transaction** for every ingested event:

1. **Sovereign record:** what was observed and concluded, kept immutable and auditable.
2. **Process log:** the same events as an **OCEL 2.0 object-centric event log** ([ocel-standard.org](https://www.ocel-standard.org/)), ready for process mining.

## Why object-centric

A Butler interaction involves several objects at once: a *turn* inside a *session*, served by a *model* through a *profile*, under a *bundle* and a *prompt version*, sometimes leading to a *goal*, a *lesson* or a *proposal*. A classic single-case log would make you pick one of these up front and duplicate or drop the rest. OCEL 2.0 keeps every relationship, and you choose the case notion at analysis time. Flatten by `Turn` to see how answers unfold. Flatten by `Proposal` to see governance. Flatten by `Bundle` to see what each configuration change did.

## Process-log model (`processlog/catalog_v1.py`, frozen)

**Activities.** There are 27 activities. An event type whose outcome changes the path is split into one activity per outcome, so process maps show the path directly:

| Event type | Activities |
|---|---|
| `model.call` | Call Model, Cancel Model Call, Time Out Model Call, Discard Stale Model Call, Fail Model Call |
| `turn.reflection` | Reflect On Turn |
| `user.correction` | Retry Answer, Request Larger Model, Stop Answer, Edit Question |
| `lesson.decided` | Approve Lesson, Approve Edited Lesson, Decline Lesson, Delete Lesson |
| `goal.decided` | Approve Goal, Decline Goal |
| `memory.search` | Search Memory |
| `tool.proposal` | Run Tool, Request Tool Approval, Skip Duplicate Tool Call, Refuse Tool Call |
| `eval.run` | Run Eval |
| `approval.decided` | Approve Proposal, Reject Proposal, Request Proposal Changes |
| `deployment.recorded` | Promote Bundle, Roll Back Bundle |

Each activity has its own table (`event_<Map>`) with typed attribute columns: integers for counts and latencies, text for enums and versions.

**Objects.** There are 14 object types. Each object id is `<prefix>:<id>`:

| Object type | Where it comes from | Attributes (with history) |
|---|---|---|
| Session, Turn, Conversation | Butler.app object refs (hashed ids) | — |
| Lesson, Goal | Butler.app object refs | Lesson: kind, status. Goal: status, step_count |
| Profile, Model, Prompt Version | Payload | Profile: family. Model: provider. Prompt Version: family |
| Bundle | Payload `bundle_version` | status (active, superseded, rolled_back) |
| Proposal | Approval and deployment events | approval_class, status, version |
| Deployment | Deployment events | action, trigger |
| Tool, Eval Suite, Dataset | Payload | Eval Suite: score_bp, passed |

Attribute history follows the standard: one initial row at `1970-01-01T00:00:00.000000Z`, then one row for each change, with `ocel_changed_field` naming the attribute that changed.

**Event-to-object qualifiers:** `for turn`, `in session`, `in conversation`, `uses profile`, `served by`, `with prompt`, `under bundle`, `proposes`, `evaluates`, `on dataset`, `decides`, `records`, `deploys`, `replaces`, `implements`.

**Object-to-object relations:**
- Turn → Session `part of`
- Turn → Conversation `part of`
- Conversation → Session `part of`
- Deployment → Proposal `implements`
- new Bundle → previous Bundle `replaces` (on a promotion) or `restored over` (on a rollback)

## Tables

Inside the store, the OCEL tables carry an `ocel_` prefix: `ocel_event`, `ocel_object`, `ocel_event_object`, `ocel_object_object`, `ocel_event_map_type`, `ocel_object_map_type`, `ocel_event_<Map>` and `ocel_object_<Map>`. Their columns are exactly the specification's (`ocel_id`, `ocel_type`, `ocel_type_map`, `ocel_time`, `ocel_changed_field`, `ocel_event_id`, `ocel_object_id`, `ocel_qualifier`, `ocel_source_id`, `ocel_target_id`). `ocel_time` is ISO 8601 UTC with microseconds.

Two views make SQL analysis quick:
- `pm_flat_log`: `(object_type, case_id, activity, timestamp_us, seq, event_id, resource, qualifier)`. Filter by `object_type` to choose the case notion.
- `pm_directly_follows`: frequency and mean wait for each pair of consecutive activities, per object type.

The sovereign tables are:

| Table | Purpose | Mutability |
|---|---|---|
| `supervisor_events` | Every accepted event: envelope columns, sealed canonical payload, payload hash, object refs | Append-only (purge only by governed retention) |
| `dead_letters` | Rejected input with a reason code and a sealed body | Append-only |
| `evidence_records` | Normalised evidence references | Append-only |
| `reflections`, `findings`, `improvement_proposals`, `supervisor_memory` | Immutable revisions `(id, revision)`; indexed shape-only columns plus a sealed body | Append-only revisions |
| `finding_evidence`, `proposal_evidence` | Links from a record revision to its evidence | Append-only |
| `experiment_runs`, `experiment_metrics` | Results comparing the baseline and the candidate | Append-only |
| `approval_decisions`, `deployment_records` | Records that Butler.app signed and recorded | Permanent |
| `audit_events` | Hash-chained audit entries | Permanent |
| `bundle_versions`, `dataset_manifests`, `component_manifests` | Immutable versions | Permanent |
| `supervisor_memory_fts` | FTS5 index over memory title and summary | Maintained by triggers |
| `outbox_events` | Supervisor → Butler.app requests waiting to be sent | State-managed |

**Guards.** SQLite triggers reject UPDATE on every append-only table, and reject DELETE except while governed retention holds the maintenance flag. Retention raises the flag, purges, lowers the flag and writes an audit entry, all in one transaction. Permanent tables reject both, always.

## Using it

```sh
cd core/intelligence/supervisor
uv run butler-supervisor status                 # store key from the developer Keychain
uv run butler-supervisor export-ocel ~/butler.ocel.sqlite
```

The exported file uses the bare specification table names and opens in OCEL 2.0 tools. It was checked with pm4py 2.x (`pm4py.read_ocel2_sqlite`, `ocel_flattening(ocel, "Turn")`, `discover_ocdfg`) on a 45-event sample: 12 turn cases, 7 object types, and directly-follows paths matching the sample. pm4py is AGPL-licensed, so it is an external analysis tool, not a Butler dependency.

## Privacy

The process log is shape-only by contract. Activities, enum and count attributes, versions and hashed identities never carry message text, answers, snippets, paths or URLs. Payloads are also kept sealed in `supervisor_events`, so the log can be rebuilt and checked against `payload_hash`. Exports are written with mode `0600`, and sharing one is the person's decision.

## Changing the model

`catalog_v1.py` and `schema_v1.py` are frozen. To add an activity, attribute or object type, create `catalog_v2.py` and `schema_v2.py` plus migration `0002`, then point `storage/schema.py` at the new versions. `test_migrated_schema_matches_the_code_metadata` fails if the migrated database and the code disagree.
