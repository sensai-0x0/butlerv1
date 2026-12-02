---
name: butler-adr-lifecycle
description: >-
  Create, list, accept, and supersede Architecture Decision Records in docs/engineering-intelligence/adr/,
  and mirror accepted decisions into engineering knowledge so agents retrieve
  them. Use for architecturally significant choices — new bridge message types,
  storage or schema changes, permissions, cross-surface flows, new dependencies —
  or when asked "why did we decide X?".
---

# Butler ADR Lifecycle

`Proposed → Accepted | Rejected`, then later `Deprecated` or `Superseded by ADR-NNNN`. Agents draft; humans decide.

## Composed Tools & Relationships
- **Script:** `scripts/adr.py` (stdlib only), which manages `docs/engineering-intelligence/adr/NNNN-slug.md`.
- **Mirrors into:** `butler-memory-curation` as `decision/*` knowledge, so hooks surface accepted ADRs.
- **Called by:** `butler-task-planning`, `.claude/agents/architect.md`.

## Steps
1. **Check for prior decisions** with `butler-context-retrieval` and `python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py list`.
2. **Draft** a proposed ADR:
   ```bash
   python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py new \
     --title "Bridge frames capped at 1 MiB" \
     --context "Chrome limits host->extension messages to 1 MB; unbounded frames risk memory exhaustion in the host." \
     --decision "Reject frames larger than 1 MiB or of length 0 on both hops." \
     --consequences "Large payloads must be chunked or referenced by id." \
     --alternatives "Stream framing (rejected: complexity)."
   ```
   Add `--supersedes N` when replacing an earlier ADR.
3. **Ask the human to decide.** Only they run, or tell you to run:
   ```bash
   python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py status 7 accepted --by "<human name>"
   ```
   Accepting an ADR that supersedes another marks the old one `Superseded by ADR-0007` automatically.
4. **Mirror accepted ADRs into memory** so retrieval finds them:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence propose --kind decision \
     --key decision/adr-0007 --title "ADR-0007: Bridge frames capped at 1 MiB" \
     --body "<decision + the one-line why>" --evidence doc:docs/engineering-intelligence/adr/0007-bridge-frames-capped-at-1-mib.md \
     --proposed-by agent:<name>
   ```
   For a superseding ADR, use `butler-intel supersede decision/adr-<old>` instead, so the lineage is kept.

## Validation
- `adr.py` exits non-zero on missing fields, unknown ADR numbers, or a human-only transition without `--by <human>`.
