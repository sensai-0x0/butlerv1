---
name: osint-tool-router
description: Selects and hydrates the right OSINT CLI tool from the multi-array registry based on entity type (domain, ip, username, email), allowed OPSEC tier (passive, semi_passive, processing), and speed. Use before running any collection command or when deciding how to pivot on a newly discovered lead.
---

# OSINT Tool Router

## When to Use
- You have a raw lead (`domain`, `ip`, `username`, `email`, or `file`) and need to choose the lowest-footprint tool.
- You are escalating from fast triage (`sherlock`) to deep extraction (`maigret`).
- You need the exact `uv run` command template without memorizing flags.

## Decision Rules (OPSEC First)
1. **Exhaust `passive` before `semi_passive`:** Always query `crtsh`, `shodan`, or `whois` before touching live platforms.
2. **Triage before deep:** For `username` leads, request `speed=fast` first; only escalate to `speed=slow` when triage returns >= 2 credible hits.
3. **Supervisor boundary:** Any tool in `SEMI_PASSIVE_TOOLS` (`sherlock`, `maigret`, `holehe`) requires `--role supervisor`. Never pass these specs to worker subagents. *(Note: Enforce this hard boundary with a runtime hook or role check, not just instructions.)*

## How to Use

### Step 1: Discover Candidate Tools
Query the compact tier arrays by entity type and allowed OPSEC tier:
```bash
uv run python .claude/skills/osint-tool-router/scripts/supervisor_registry.py \
  find --type <domain|ip|username|email|file> \
  --tiers <passive|semi_passive|processing> \
  [--speed <fast|med|slow>]
