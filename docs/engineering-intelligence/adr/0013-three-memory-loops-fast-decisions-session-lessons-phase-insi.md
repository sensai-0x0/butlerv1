# ADR-0013: Three memory loops: fast decisions, session lessons, phase insights

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

ADR-0011 gave engineering memory one governed hierarchy, but only one rhythm: hooks capture events, a session-end worker reflects, and a person approves knowledge. Two kinds of learning had no home. Within a session, the model's own decisions were not remembered, so it could contradict itself after a few turns or a context compaction. Across sessions, patterns that no single session can see (the same failure every week, a decision reversed again and again) were never surfaced; each session's reflection is local.

Constraints: hooks are stdlib-only and offline (ADR-0011); transcripts and raw model output are never stored; only a named person promotes memory to knowledge (ADR-0012).

## Decision

Memory moves through the tiers on three loops, defined in `domain/memory.py` (`LOOPS`):

| Loop | Cadence | Writes | Reads back |
|---|---|---|---|
| Fast | every turn | working tier: structured decisions | this session's decisions, injected by the prompt hook |
| Session | session end, pre-compact | episodic, reflective, candidate | approved knowledge, via the snapshot |
| Phase | milestone complete | new **phase** tier (`phase_reviews`), candidates | the review, read by people |

1. **Fast loop: decisions are structured records, not model output.** `butler-intel decide` records the decision (≤140 chars), reason, up to 3 rejected alternatives, and an optional `durable` flag. `--ack` and `--reverse` append status records; nothing is edited. Text is redacted and secret-shaped text is refused. The command touches only the session journal, so it needs no database. The SessionStart hook records the live session id so agents need not pass it. The UserPromptSubmit hook shows the session's decisions back, newest first, within 40% of the context budget.
2. **Session loop learns from decisions.** A reversed decision becomes a pitfall candidate; a durable decision that held to session end becomes a decision candidate.
3. **Phase loop runs at a phase juncture: when a milestone completes.** `butler-intel consolidate --phase <id>` reviews the window since the previous review with fixed rules (`governance/insights.py`, no model): recurring failures (3+ sessions) and decision churn (2+ sessions) become pitfall candidates; review backlog (14+ days), dormant knowledge and eval decline (>0.05) are reported only. The review is append-only and audited. The trigger is explicit: the `butler-phase-review` skill, an AGENTS.md rule, and an advisory reminder from the Stop hook when `plans/MILESTONES.md` changes.

## Consequences

- Agents must choose to record decisions; the rules say when (real alternatives that later work depends on). Unrecorded decisions are simply not remembered.
- Phase reviews only see experiences still inside the 30-day retention window. Long phases need a review at least monthly, or a longer retention for that purpose (a future decision).
- Insight rules are deterministic and conservative; they will miss subtle patterns a model might find. Adding model-based consolidation later would need its output validated and kept as proposals, like everything else.
- Migration `0003_memory_loops.sql` adds the `decision` experience kind and `phase_reviews`; checksums of earlier migrations are unchanged.
- Kept true by `tests/test_decisions.py`, `tests/test_phase_loop.py` (both adapters, plus Postgres append-only), and the hook round-trip tests in `tests/test_hooks_and_layering.py`.

## Alternatives considered

- **Capture the model's last message automatically each turn.** More complete, but it stores model output and bends the no-transcript rule. Rejected.
- **Keep decisions in memory only for the session.** Consistent within a session, but the session loop could never learn from reversals. Rejected.
- **Run the phase loop on a timer, or on every merge to main.** Not tied to the moment a phase's lessons are clearest, and merges are too frequent. Rejected for an explicit milestone trigger; a cadence can be added later.
- **Let the phase loop update knowledge directly.** Faster, but violates human-only promotion (ADR-0012). Rejected.
