# ADR-0004: Name runs with an exported naive Bayes table, derived at read time

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The extension showed one undifferentiated trail; users could not tell one piece of work from another. The synthetic dataset's event stream turned out to carry no signal, but its workflow executions do. The model has to run inside an MV3 service worker with no remote code, no `eval`, and a small bundle.

## Decision

- Split the trail into runs at pauses over 10 minutes (`src/core/runs.ts`).
- Name each run with a multinomial naive Bayes classifier over site unigrams and bigrams, trained in `mlOps/` on executions projected to the extension's sites, plus an "other" class drawn from unstructured browsing.
- Export it as a JSON table of log-probabilities (about 5 KB), validate it with Zod at load, and score it with a 30-line TypeScript function that mirrors a Python reference scorer.
- Show a name only above the validation-tuned threshold (0.85) and with at least two distinct sites; otherwise say "Not a workflow yet".
- Derive runs and names every time the view is built; store only the trail.

## Alternatives considered

- **Hand-written rules per workflow.** Transparent, but brittle and impossible to tune against data.
- **Gradient boosting or a small neural net.** No accuracy gain on this data, larger, and not trivially portable to Swift.
- **On-device LLM.** Heavy, slow, and unnecessary for a five-class sequence problem.
- **Store the names.** Faster to read, but stale after a model update and more data to purge on revocation.

## Consequences

- A model update renames past runs for free, and forgetting the trail forgets the names.
- Parity is enforced by a 40-case fixture; a runtime change that drifts from Python fails the build.
- Workflows on a single site (pull request review) are invisible until page-area features are added.
