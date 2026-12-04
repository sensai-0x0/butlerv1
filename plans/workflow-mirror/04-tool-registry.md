---
title: "04. Tool Adapter Registry & Execution Rules"
source: "../raw-project.md (§ 6), ../AGENT-PROMPT.md"
---

# Tool Adapter Registry Specification

The planner may **only** invoke tools registered in the typed tool catalog (strict allow-list).

## 1. Required Metadata per Tool

Every registered tool must define all 15 metadata fields:

1. `Tool name`
2. `Connector`
3. `Description`
4. `Input JSON schema`
5. `Output JSON schema`
6. `Risk level` (`read | low_risk_write | high_risk_write`)
7. `Required permissions`
8. `Approval policy`
9. `Retry policy`
10. `Timeout`
11. `Idempotency behavior`
12. `Undo strategy`
13. `Rate limit`
14. `Authentication requirements`
15. `Failure states`

---

## 2. Initial Tool Allow-List (with Risk & Approval Matrix)

### LLM Tools
| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `llm.extract_structured_data` | Extract decisions, owners, dates, risks, and actions | Read-like | No |
| `llm.summarize` | Summarize source material | Read-like | No |
| `llm.draft_document` | Create a project update draft | Low-risk write | Preview + approval |
| `llm.critique_draft` | Check completeness and consistency | Read-like | No |
| `llm.map_fields` | Map extracted facts to database fields | Low-risk write | Preview + approval |

### Notes Tools
| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `notes.read_note` | Read a user-selected note | Read | Context consent |
| `notes.search_notes` | Find related notes | Read | Context consent |
| `notes.create_note` | Create a local note | Low-risk write | Preview + approval |
| `notes.append_to_note` | Append to an existing note | Low-risk write | Preview + approval |

### Notion-Style Database Tools
| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `database.describe_schema` | Read database/data-source schema | Read | Connector consent |
| `database.query_records` | Search existing records | Read | Connector consent |
| `database.read_page` | Read a record/page | Read | Connector consent |
| `database.create_page` | Create a new record | High-risk write | Explicit approval |
| `database.update_page_properties` | Update a record | High-risk write | Explicit approval |
| `database.append_page_content` | Append content to a page | High-risk write | Explicit approval |

### Chrome Web Tools
| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `web.capture_selection` | Capture user-selected text | Read | Explicit invocation |
| `web.read_page_context` | Read page title, URL, and visible text | Read | Explicit invocation |
| `web.open_url` | Open a URL | Low-risk | User action |
| `web.draft_content` | Prepare content for a web app | Low-risk write | Preview + approval |

---

## 3. Pre-Call Gate & Tool Execution Rules

### Mandatory 6-Step Gate Before Calling Any Tool (`AGENT-PROMPT.md`)
1. Confirm the tool is allow-listed.
2. Validate arguments against its Input JSON Schema.
3. Check dependencies and preconditions.
4. Determine approval requirement.
5. Log the intended call.
6. Execute only after required approval.

### General Execution Rules
1. **Read tools** may run automatically after context/connector permission is granted.
2. **Low-risk writes** must be previewed and require one-click approval in v1.
3. **High-risk writes** must **always** require explicit approval.
4. **Idempotency:** All writes must be idempotent or safely retryable.
5. **Audit logging:** Every tool call must be logged with `arguments`, `result`, timestamps (`started_at`, `completed_at`), `run_id`, and `step_id`.
6. **Allow-list enforcement:** The agent cannot invoke any tool outside the registered allow-list.
7. **Schema validation:** Validate all arguments against the tool's Input JSON Schema before execution.
8. **Source grounding:** Ground every extracted fact in source spans from the original input.
