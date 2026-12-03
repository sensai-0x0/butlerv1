---

### Skill 2: `osint-pivot-collector`

Teaches the operator or agent **how to execute a hydrated tool safely**, preserve evidence, normalize output into the shared `pivot_leads` contract, and either loop back to `osint-tool-router` or sanitize for a worker subagent.

```markdown
---
name: osint-pivot-collector
description: Executes a hydrated OSINT tool spec inside an isolated UTC workspace, hashes raw evidence (SHA-256), normalizes findings into a standard pivot_leads JSON contract, and enforces PII redaction before worker handoff. Use immediately after osint-tool-router returns a tool spec.
---

# OSINT Pivot Collector

## Pre-Flight Checklist (Mandatory)
Before executing any hydrated command:
- [ ] **OPSEC verified:** Confirm VPN killswitch is active or `--proxy socks5h://127.0.0.1:9050` is set.
- [ ] **Scope verified:** Confirm the target identifier is within the approved Priority Intelligence Requirement (PIR).
- [ ] **No raw PII in paths:** For emails, name the output folder with an 8-character SHA-256 prefix instead of the raw address.

## Execution Procedure

### 1. Initialize UTC Workspace
```bash
TS=$(date -u +"%Y%m%dT%H%M%SZ")
SAFE_ID=$(printf "\%s" "$TARGET" | sha256sum | cut -c1-8)
OUT="raw_evidence/${TOOL_ID}/${SAFE_ID}_${TS}"
mkdir -p "$OUT"
