---
name: butler-phase-review
description: >-
  Run the phase loop of Butler's engineering memory: consolidate common insights
  across every session since the last review (recurring failures, decisions that
  keep being reversed, review backlog, dormant knowledge, eval decline) and file
  the durable ones as candidates for human review. Use when a milestone (M0-M6)
  or a plan phase is checked off, when the Stop hook says plans/MILESTONES.md
  changed, or when asked "what did this phase teach us?".
---

# Butler Phase Review

The slow loop of the memory hierarchy ([ADR-0013](../../../docs/engineering-intelligence/adr/0013-three-memory-loops-fast-decisions-session-lessons-phase-insi.md)). It turns many sessions into one append-only **phase review** and, where an insight is worth keeping, a **candidate**. It never produces approved knowledge.

## Composed Tools & Relationships
- **Backed by:** `butler_intelligence.application.consolidate_phase` with the rules in `governance/insights.py` (deterministic, no model).
- **Triggered by:** checking off a milestone in `plans/MILESTONES.md`; `.claude/hooks/stop_check.py` reminds you when that file changed.
- **Fed by:** the fast loop (`butler-intel decide`) and the session loop (`butler-session-reflection`).
- **Hands off to:** `butler-memory-curation` (a person reviews the candidates), `butler-agent-evaluation` (if an eval decline is reported), `butler-adr-lifecycle` (if a churned decision needs settling).

## Rules (deterministic)
| Insight | Rule | Candidate |
|---|---|---|
| Recurring failure | Same command, suite or guard failed in ≥3 sessions | `pitfall/recurring-<label>` |
| Decision churn | Same decision reversed in ≥2 sessions | `pitfall/decision-churn-<decision>` |
| Review backlog | A candidate pending ≥14 days | none (report only) |
| Dormant knowledge | Scoped knowledge whose paths nobody touched | none (suggest review; never retire) |
| Eval decline | A metric fell by >0.05 between the first and last run | none (report only) |

## Steps
1. Confirm the milestone is really complete (its checklist items are verified, per AGENTS.md §2).
2. Run the review. The window starts where the previous review ended (or 30 days back):
   ```bash
   uv run --project engineering-intelligence butler-intel --json consolidate --phase <milestone> --by agent:<your-name> --verbose
   ```
3. Read the insights. Add the judgment the rules can't make: if a theme points at a missing rule or ADR, propose it with evidence (`butler-memory-curation`, `butler-adr-lifecycle`).
4. Tell the user the phase, the insight count, and how many candidates await review. Don't approve them.
5. Log the review in `plans/PROGRESS.md` (AGENTS.md §2), citing the review id.

## Validation
- Exit code `0`, and the review appears in `butler-intel phase-reviews --phase <milestone>`.
- Phase ids are 1–40 characters of letters, digits, `.`, `_` or `-` (for example `M3`).
- Experiences expire after 30 days, so in a long phase run a review at least monthly.
