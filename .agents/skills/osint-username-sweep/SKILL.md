---
name: osint-username-sweep
description: Supervisor-only semi-passive username enumeration using sherlock (fast triage) and maigret (deep profile extraction). Use when pivoting from a known handle or validating alias reuse across platforms.
metadata:
  role: supervisor-only
  collection_tier: semi-passive
  tools: [sherlock, maigret]
---

# OSINT Username Sweep (Supervisor Only)

## Access & Guardrails
- **Supervisor Exclusive:** Never delegate execution of `sherlock` or `maigret` to worker subagents. Run collection here, write raw output to `raw_evidence/`, and pass only sanitized summaries downstream.
- **OPSEC Gate:** Confirm VPN/Tor proxy is active before execution. Never run without `--proxy` (or verified VM-wide VPN killswitch).
- **Scope Check:** Verify the target handle matches the approved Priority Intelligence Requirement (PIR) before running.

## Inputs
- `username` (string, required): Target handle to enumerate.
- `mode` (`triage` | `deep`, default: `triage`):
  - `triage`: Runs `sherlock` for rapid cross-platform presence.
  - `deep`: Runs `maigret` for extended site coverage and profile metadata extraction.
- `proxy` (string, optional): e.g., `socks5h://127.0.0.1:9050`.
- `out_dir` (path, default: `raw_evidence/usernames/<username>_<UTC_TIMESTAMP>`).

## Execution Procedure

1. **Create Timestamped Workspace (UTC):**
   ```bash
   TS=$(date -u +"%Y%m%dT%H%M%SZ")
   OUT="raw_evidence/usernames/${USERNAME}_${TS}"
   mkdir -p "$OUT"
