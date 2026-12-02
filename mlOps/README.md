# MLOps

Models Butler learns from the synthetic developer dataset in `data/` (see `data/README.md`).

```sh
uv sync
uv run python -m butler_ml.train          # train, evaluate, write artifacts + report, ship browser model
uv run python -m butler_ml.train --mlflow # also log the run to ./mlruns
uv run pytest -q                          # unit tests (fast; no training)
```

| Model | File | Used by |
|---|---|---|
| Workflow recognizer, browser sites (naive Bayes) | `artifacts/workflow-recognizer.browser.json` | Chrome extension, copied to `core/chrome/workflow-mirror/src/models/` with a parity fixture |
| Workflow recognizer, all tools and operations | `artifacts/workflow-recognizer.full.json` | Future Mac and IDE surfaces |
| Next step (order-2 Markov with backoff) | `artifacts/next-step.json` | Future "usual next" cue |

Results and the data audit are in `reports/REPORT.md`, regenerated deterministically on every run.

Known data limits, found by `butler_ml/audit.py`:
- `events.jsonl` carries no signal for activity type or next tool (chance-level, p≈0.6).
- `ground_truth_labels.jsonl` references executions that mostly belong to other users or workflows (2 of 300 consistent), so it is not used for evaluation. A stratified execution split is used instead.
- "Pull Request Review" happens on GitHub alone, so the browser model cannot see it at site level; it needs page-area features.

Fix these in the generator before treating any metric as evidence of real-world accuracy.
