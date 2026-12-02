# Train and ship models

Use when `mlOps/data/`, `butler_ml/` or the extension's site presets change.

```sh
cd mlOps
uv sync
uv run python -m butler_ml.train            # about 2 minutes; the audit's permutation test dominates
uv run python -m butler_ml.train --mlflow   # also log params, metrics and artifacts to ./mlruns
uv run python -m butler_ml.train --no-ship  # train and report without touching the extension
```

## What it writes

| File | Purpose |
|---|---|
| `artifacts/workflow-recognizer.browser.json` | The shipped model |
| `artifacts/workflow-recognizer.full.json`, `artifacts/next-step.json` | Exported, not yet used by an app |
| `reports/metrics.json`, `reports/REPORT.md` | Audit and evaluation; commit both |
| `core/chrome/workflow-mirror/src/models/workflow-recognizer.json` | Copy of the browser model |
| `core/chrome/workflow-mirror/src/models/workflow-recognizer.fixture.json` | 40 held-out parity cases |

Outputs are deterministic. If nothing in the inputs changed, `git diff` is empty after a run.

## Ship checklist

1. `uv run pytest -q` passes.
2. Read `reports/REPORT.md`. Check the audit table and that gated precision is reported against the 90% target.
3. `cd core/chrome/workflow-mirror && bunx vitest run src/core/workflowModel.test.ts src/core/runs.test.ts` passes. A parity failure means the TypeScript scorer or featuriser drifted from `butler_ml/sequences.py`.
4. Update the numbers in [evaluation.md](../evaluation.md) if they moved.

## Changing features

`featurize` exists twice: `mlOps/butler_ml/sequences.py` and `core/chrome/workflow-mirror/src/core/workflowModel.ts`. Change both in the same commit, retrain, and let the parity fixture prove they match. Site ids in `BROWSER_SITES` must match `SITE_PRESETS` in `src/core/sites.ts`.

## When the data improves

Re-run the audit first. If `activity_from_events` or `next_integration_from_events` starts showing signal, or ground-truth consistency rises above 95%, those targets become trainable and the labels usable for evaluation; add the models then, not before.
