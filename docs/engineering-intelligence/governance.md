# Governance

Who is allowed to decide what. Butler's rule of thumb: the user decides, the Mac enforces, Chrome mirrors, and models only ever propose.

## Consent

| Control | Owner | Default | Effect |
|---|---|---|---|
| `enabled` (kill switch) | Mac, mirrored to Chrome | On | Off: nothing observed or recorded, recording discarded, cursor unregistered, no runs sent over the bridge. |
| `learningEnabled` | Mac (user-scoped Keychain marker), mirrored | **Off** | On: habit counts and corrections are kept. Off: they are purged on both sides. |
| `consentGeneration` | Mac | 1 | Bumped on every revocation. Any side seeing a new value discards what it learned. |
| Site access | Chrome host permissions | None granted | Butler sees structure only on granted sites. Everything else is "Another site". |
| Notes folders | Mac, chosen in an open panel | None | The notes connector reads only inside these, after `realpath` containment checks. |

Changes flow both ways and the Mac wins: Chrome sends `consent_update`, the Mac applies it and pushes back its own values. Revoking learning anywhere purges everywhere (see [memory-model.md](memory-model.md#forgetting)). A missing or unreadable consent marker means learning is off.

## Authority: the tool gate

Every tool call goes through `ToolRegistry.evaluatePreCallGate` (`core/macos/Sources/ButlerCore/Registry/ToolRegistry.swift`):

1. **Allow-list.** The tool must be registered with typed metadata. Tools whose names start with `email.send`, `payment.`, `database.delete` or `shell.exec` are refused outright.
2. **Arguments.** Validated against the tool's input schema.
3. **Order.** Every `depends_on` step completed, every precondition satisfied (for example `schema_inspected` before a database write).
4. **Risk.** `read` runs freely; `low_risk_write` and `high_risk_write` need approval, as does any step marked `approval_required`.
5. **Audit.** The intended `ToolCall` is logged before it runs.
6. **Approval and idempotency.** Writes run only after approval, keyed by a deterministic idempotency key. A repeated key returns the earlier result instead of writing twice.

Writes also take a pre-write snapshot so the user can roll back from Activity.

## What Butler will never do (v1)

- Send email or messages, post to GitHub or Linear, make payments, or delete records.
- Run shell commands or tasks.
- Act on a model's or LLM's output directly. Output is validated against a schema and becomes a proposal the user reviews.
- Steal focus, take over Tab or typing, or open unasked popups.
- Read keystrokes, page text, the clipboard, the screen or the microphone.

## Privacy lines

| Boundary | Enforcement |
|---|---|
| Page content | Chrome records structural paths (`normalizePath` replaces ids with `:id`, drops query and hash, caps depth) and the *kind* of control clicked (`button`, `link`). Password and hidden inputs are never described. |
| Bridge payloads | Closed schemas on both sides; unknown fields are rejected, not stripped. Runs carry site names, not URLs. Pinned by fixtures such as `activity-sync-url-smuggled.json` and `workflow-saved-keystroke-step.json`. |
| Logs | `os.Logger` and the extension logger record error categories, never payloads, paths, URLs, note text or credentials. |
| Secrets | Keychain only, not synced to iCloud. Never in the database, logs or bridge. |
| Network | No listening ports. The only outbound call is to the LLM provider, and only when the user saves their own key. Without a key, drafting uses local rules. |
| Bridge peers | Socket mode `0600`, peer UID checked with `getpeereid`, Native Messaging `allowed_origins` pinned to the extension ID. |

## Models

- **Confidence is not permission.** A recognised workflow changes a label, never what Butler is allowed to do.
- **No self-training.** Navigation Butler causes is stamped `butlerInitiated` and never learned from. Picker opens, dismissals and cancels are not training signals.
- **Ship only what is measured.** A model reaches the extension only with a parity fixture proving the runtime matches the trainer, a gated threshold chosen on validation data, and a report that states its data limits ([evaluation.md](evaluation.md)).
- **Synthetic data is not evidence of real accuracy.** Current models are trained on synthetic data with known defects; that is stated wherever they are used.

## Accountability

Every plan, tool call, approval, rejection, edit, rollback and consent change is written to `audit_events` with an actor and a summary, and shown under **Activity and undo** on the Mac. Edits a user makes before approving are recorded as learning signals only while learning is on.

## Changing a rule here

A change to consent semantics, the gate, the never-do list, or a privacy line needs an ADR in [adr/](adr/README.md) and a test that fails without it. Relaxing any of them also needs a fixture or test proving the new boundary.
