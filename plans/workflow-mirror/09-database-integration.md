---
title: "09. Notion-Style Database Integration (Projects)"
source: "../raw-project.md (§ 11)"
---

# Notion-Style Database Integration Specification

## 1. Initial Database Schema: `Projects`

| Field | Type | Required | Purpose |
|---|---|---|---|
| `Project` | Title | Yes | Project name |
| `Status` | Select | Yes | Current state |
| `Owner` | Text or People | No | Accountable person |
| `Due date` | Date | No | Next milestone |
| `Decisions` | Rich text | No | Decisions from meeting |
| `Risks` | Rich text | No | Open risks |
| `Action items` | Relation or rich text | No | Follow-up tasks |
| `Source note` | URL or relation | Yes | Traceability |
| `Last updated` | Date | Yes | Audit field |

---

## 2. Eight Mandatory Integration Rules

1. **Inspect schema first:** Before any write, call `database.describe_schema`.
2. **Validate fields:** Validate every proposed field against the actual live schema.
3. **Concrete mapping:** Map abstract extracted fields to actual database property names/IDs.
4. **Fail on mismatch:** Reject unsupported or incompatible field types before preview/write.
5. **Field-level diff:** Show a field-level diff preview before committing.
6. **Explicit approval gate:** Require explicit user approval before `database.create_page` or `database.update_page_properties`.
7. **Rollback snapshot:** Store a pre-write snapshot for supported rollback scenarios.
8. **Idempotency:** Attach an idempotency key derived from `(task_id, target_record, operation)`.
