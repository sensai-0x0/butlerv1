---
name: butler-agent-evaluation
description: >-
  Measure agent and memory effectiveness: run retrieval eval datasets (recall@k,
  MRR) with regression detection, and report session health (tool failure rate,
  guard denials, test pass rate). Use after adding or superseding knowledge,
  after changing ranking/redaction, before milestones, or when agents seem to
  repeat mistakes.
---

# Butler Agent Evaluation

## Composed Tools & Relationships
- **Backed by:** `butler_intelligence.evaluation` (datasets, metrics, runner) and `application.evaluate_agent`.
- **Datasets:** `engineering-intelligence/evals/*.jsonl`. See `evals/README.md` for the format.
- **Feeds:** `butler-memory-curation` (missing or poorly ranked knowledge), `butler-regression-learning`.
- **Agent:** `.claude/agents/evaluation-engineer.md`.

## Steps
1. **Retrieval quality.** Each run is stored, and the next run is compared against it:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json eval engineering-intelligence/evals/retrieval.jsonl --k 5
   ```
   Exit `2` means it failed: below recall@k 0.8 or MRR 0.6, or a drop of more than 0.05 against the previous run. The `cases` field lists the queries that missed.
2. **Dry run** while authoring cases, without persisting a baseline:
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json eval engineering-intelligence/evals/retrieval.jsonl --no-persist
   ```
3. **Session health:**
   ```bash
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json health                 # recent activity
   PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json health --session <id>
   ```
4. **Interpret.** A high guard-denial count on one rule means agents lack that knowledge, so propose it. A rising tool failure rate means a broken command or doc, so fix it or record a pitfall. A low test pass rate at session end means unverified work.
5. **Package quality:** `cd engineering-intelligence && uv run --group dev pytest --cov` (coverage must be 80% or above).

## Validation
- Report the metrics with the exact command output. Never claim a pass without a run.
