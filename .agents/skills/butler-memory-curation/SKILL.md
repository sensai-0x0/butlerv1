---
name: butler-memory-curation
description: >-
  Propose, review, supersede, and retire Butler engineering knowledge under human
  governance. Use to record a durable lesson, rule, or pitfall with evidence; to
  walk a human through pending candidates; or to update knowledge that the code
  has outgrown. Agents propose — only a named human approves.
---

# Butler Memory Curation

The governed write path for engineering memory. Policy is enforced in `engineering-intelligence/src/butler_intelligence/governance/`: key format, body length, evidence of at least 1 item, secret rejection, human-only approval, and one active version per key.

## Composed Tools & Relationships
- **Inputs from:** `butler-session-reflection`, `butler-regression-learning`, `butler-adr-lifecycle` (decision candidates), and direct observations.
- **Read side:** `butler-context-retrieval`. **Quality gate:** `butler-agent-evaluation`.
- **Rules:** `.agents/rules/engineering-intelligence.md`, `.claude/rules/memory-governance.md`.

## Agent steps (propose)
1. Check that the lesson isn't already captured: `butler-intel retrieve "<topic>"`, plus CLAUDE.md, AGENTS.md, and the rules.
2. Propose with evidence (`kind:ref`, where kind is one of experience, test, commit, file, doc, or human):
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json propose \
     --key pitfall/wxt-runtime-content-scripts --kind pitfall \
     --title "Presence cursor must be registered at runtime" \
     --body "Static content_scripts in the manifest require broad host permissions; register with scripting.registerContentScripts after the user grants an origin." \
     --scope core/chrome/ --evidence file:core/chrome/workflow-mirror/src/entrypoints/background.ts \
     --proposed-by agent:<your-agent-name>
   ```
3. To change active knowledge, propose a new version instead of a near-duplicate key:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence supersede <key> --title "..." --body "..." --evidence commit:<sha> --proposed-by agent:<name>
   ```

## Human steps (review) — run only when the user asks
```bash
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence candidates --verbose
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence approve <candidate-id> --reviewer "<human name>" --rationale "<why>"
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence reject  <candidate-id> --reviewer "<human name>" --rationale "<why>"
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence retire  <key> --reviewer "<human name>" --rationale "<why>"
```
When walking a human through review, present each candidate's title, body, evidence, and your recommendation, then run their decision verbatim.

## Validation
- `propose` exits `1` with the policy violations listed. Fix the candidate; don't work around the policy.
- `approve` refuses agent identities (`agent:*`, `subagent:*`, `claude*`, `hook:*`).
