---
title: "06. Permission, Privacy & Safety Model"
source: "../raw-project.md (§ 8), ../AGENT-PROMPT.md"
---

# Permission & Safety Model

## 1. Nine-Tier Permission Matrix

| Tier | Examples | Default Policy |
|---|---|---|
| `Read context` | Selected text, active page title, accessible note | Explicit user invocation |
| `Read connected system` | Query database, read note, search files | Per-connector consent |
| `Low-risk write` | Create draft, append to private note | Preview + approval in v1 |
| `High-risk write` | Create/update database record, modify shared document | Explicit approval |
| `External communication` | Send email, post message, invite user | Always require approval (non-goal in v1) |
| `Destructive action` | Delete record, overwrite file, revoke access | **Forbidden in v1** |
| `Screen access` | Read screen contents | **Off by default** |
| `Clipboard monitoring` | Continuously read clipboard | **Forbidden** |
| `Accessibility control` | Control another app's UI | **Off by default; fallback only** |

### Additional PoC Prohibitions (`AGENT-PROMPT.md`)
- Do **not** passively monitor the screen, clipboard, **microphone**, or user activity.
- Do **not** send email, post messages, delete records, **make purchases**, or **modify permissions** in the PoC.
- Do **not** retain more context than needed for the active task.
- Do **not** save or run an inferred workflow without explicit user confirmation.

---

## 2. macOS Security & Privacy Requirements

- Request only permissions required for an active feature.
- Explain clearly what data will be accessed *before* requesting permission.
- Provide per-connector enable/disable controls.
- Store OAuth tokens and API keys in the **macOS Keychain** (or equivalent secure local credential store).
- Never log raw credentials, full page contents, or unnecessary personal data.
- Provide user controls to **"Forget this workflow"** and **"Delete local history"**.

---

## 3. Chrome MV3 Permission Boundaries

### Minimum Viable Permission Set (`manifest.json`)
```json
{
  "permissions": [
    "activeTab",
    "scripting",
    "sidePanel",
    "contextMenus",
    "storage",
    "nativeMessaging"
  ]
}
```

### Forbidden Permissions in v1
Do **not** request:
- `tabs`
- `cookies`
- `webRequest`
- `clipboardRead`
- Broad `host_permissions` (e.g., `<all_urls>`)

Use `activeTab` for temporary access only after explicit user invocation; run content scripts in isolated worlds and scope programmatic injection strictly via `scripting` + `activeTab` or narrow connector patterns.
