# Memory model

This page is about **product memory**: what Butler remembers about its user. The coding agents that build Butler have a separate **engineering memory** with its own store (PostgreSQL), access control and retention; the two never share storage or code ([ADR-0011](adr/0011-memory-domain-separation-and-a-governed-engineering-memory-h.md), [ADR-0006](adr/0006-mac-owns-memory-and-consent.md)). Engineering memory is one governed hierarchy: working (session journal) → episodic (experiences) → reflective → candidate (hypothesis) → knowledge (semantic, procedural, normative), and only approved knowledge is ever put in an agent's context.

Butler remembers six kinds of thing, and keeps them apart because each has a different reason to exist, a different consent rule, and a different way to be forgotten. Mixing them is how an assistant ends up learning from something the user never agreed to share.

| Kind | Example | Consent | Survives "forget"? |
|---|---|---|---|
| 1. Working context | The trail of places, today's runs | Butler on | n/a, never kept long |
| 2. Observed habits | "GitHub pull request, then Linear issue, 4×" | Learning on | No |
| 3. Taught routines | A workflow the user recorded and named | The user's explicit save | Yes |
| 4. Corrections | "User changed Owner from Ana to Sam before approving" | Learning on | No |
| 5. Records of action | Plans, tool calls, approvals, audit log, rollback snapshots | Always kept, for accountability | Yes, until "delete local history" |
| 6. Permissions and secrets | Granted sites, notes folders, API keys, consent marker | The grant itself | Yes, until revoked |

## Where each kind lives

### Chrome

| Key | Area | Holds | Bounds |
|---|---|---|---|
| `butler:presence` | `storage.session` | Mode, trail (1), recording, habit counts (2), last place | Trail 60, recording 40, transitions 50 (oldest pruned). **Gone when the browser closes.** |
| `butler:settings` | `storage.local` | Mirrored consent (6), cursor and site choices | Validated on load; malformed data falls back to defaults |
| `butler:drafts` | `storage.local` | Recorded workflows (3) and their outbox state (`syncedAtMs`) | 20 drafts |
| Host permissions | Chrome | Granted sites (6) | Removed by the user in Actions or Chrome |

Runs and workflow names are never stored. They are recomputed from the trail each time, so a better model renames old runs for free and nothing stale lingers.

### Butler for Mac

Everything durable is in `~/Library/Application Support/Butler/` (mode `0700`), in a GRDB database whose row payloads are sealed with AES-256-GCM. `secure_delete` is on. The key lives in the Keychain.

| Table | Kind |
|---|---|
| `observed_transitions` | 2 (see gaps) |
| `workflows`, `workflow_versions` | 3 (`created_from = user_saved`); also 2 when `inferred` |
| `learning_signals` | 4 |
| `tasks`, `runs`, `tool_calls`, `approvals`, `audit_events`, `projects_snapshots`, `telemetry_events` | 5 |
| `projects_records`, `connector_configs`, `prompt_versions` | Working data for connectors |

| Keychain item | Kind |
|---|---|
| Consent marker: `consentGeneration`, `learningEnabled` (not synced to iCloud) | 6 |
| Storage key, Gemini key, Notion token | 6 |

In memory only: the live Chrome activity snapshot, the active candidate, and authorised notes folders (see gaps).

## Forgetting

| Trigger | What happens |
|---|---|
| Learning turned off (either app) | Mac: new `consentGeneration`, `purgeAllInferredHistory` (learning signals, observed transitions, inferred workflows). Chrome: habit counts, trail and last place cleared. Saved workflows stay. |
| "Forget what Butler learned" (Mac Settings) | Same purge, a new generation, and a `consent_update` push so Chrome forgets at once, not at its next reconnect. |
| Butler paused | Recording discarded; nothing new is observed. Memory is kept. |
| Browser closed | Session presence (trail, habit counts) is gone. |
| "Delete local history" (`purgeAllLocalHistory`) | Everything in kinds 1, 2, 4 and 5, then WAL checkpoint and `VACUUM` so freed pages are overwritten. |
| Saved workflow forgotten (Mac context menu) | That workflow and its versions. |

A consent marker that is missing or unreadable fails closed: learning is treated as off.

## Rules

1. **Never learn from Butler's own actions.** Steps stamped `butlerInitiated` are dropped before they reach any memory.
2. **Structure, not content.** Memory holds site names, structural paths and readable places. It never holds page text, URLs with identifiers, typed input or file contents.
3. **Derived over stored.** Runs, names and patterns are computed from minimal stored facts, so removing the facts removes everything derived from them.
4. **Bounded everywhere.** Every list has a cap and evicts the oldest.
5. **The user's explicit work outlives inference.** Forgetting habits never deletes a workflow the user saved.

## Known gaps

- **Habits don't persist on the Mac.** `observed_transitions` exists and is purged correctly, but nothing writes to it. Chrome sends `context_event` while learning is on, and the Mac uses it only to decide on a candidate. Today a user's habits last as long as the browser session. Gen 2 ("Open your usual next file") needs the Mac to record transitions under the thresholds in the architecture guide (≥4 of the latest 10 transitions in 14 days, ≥3 to the same target on ≥2 days, ≥75% share).
- **Authorised notes folders are not persisted.** `LocalMarkdownNotesConnector` holds them in memory, so they must be granted again after every launch. They should live in `connector_configs`, ideally as security-scoped bookmarks.
- **Activity snapshots carry timestamps.** They are in memory only and never written, but if the Mac ever persists them, timestamps of when someone worked become kind 2 data and need the learning consent.
