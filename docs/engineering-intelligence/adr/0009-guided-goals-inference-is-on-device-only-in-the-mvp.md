# ADR-0009: Guided Goals inference is on-device only in the MVP

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The concept note describes research and specialist agents that imply web access and cloud models. OnDeviceModelClient states Butler never falls back to a cloud model, and product code makes no network calls. CLAUDE.md keeps cloud inference out of scope until asked.

## Decision

Goal capabilities in the MVP are limited to user input, questionnaires, deterministic template fill, on-device drafting, summarising material the user supplies, document reconciliation and checklists. There is no web research and no cloud model. When the on-device model is unavailable every task offers a manual path. Model output is untrusted, validated, and tagged as an estimate or recommendation until the user confirms it.

## Consequences

Drafts are shorter and section-by-section because of on-device context limits. Market research is guided by the user's sources. Adding cloud inference later requires a superseding ADR and a per-goal opt-in.

## Alternatives considered

Cloud model behind opt-in (deferred: needs its own ADR, consent and data-handling review). Web research via the Chrome extension (deferred: bridge contract churn and scope).
