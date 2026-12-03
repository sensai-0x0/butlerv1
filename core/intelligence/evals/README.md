# Product evals (`butler_runtime`)

Separate from `engineering-intelligence/evals/`; no shared data or code.

| Suite | Provider | Metric |
|---|---|---|
| `routing` | fake (CI) | share of tasks routed to the expected tier (ADR-0019) |
| `context` | fake (CI) | exact match of selected memory items (sensitive dropped, caps) |
| `approval` | fake (CI) | tool proposals resolved through the host, model told when approval is pending, no repeats |
| `intent` | cloud (on demand) | intent classification accuracy (`classify.intent`) |
| `extraction` | cloud (on demand) | source-span coverage: quoted text found in the cited line |

```sh
uv run python -m butler_runtime.evals                 # fake-provider suites, compares with history
uv run python -m butler_runtime.evals --provider cloud --suite intent --suite extraction   # needs dev Keychain keys
```

Exit code 2 when a suite is below `thresholds.json` or drops more than 0.05 from its previous run
(history in `evals/results/history.jsonl`, not committed).
