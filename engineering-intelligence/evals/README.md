# Retrieval eval datasets

One JSON object per line (`//` comment lines and blank lines are ignored):

```json
{"id": "chrome-perms", "query": "which permissions can the extension request", "expected": ["rule/mv3-permissions"], "path": "core/chrome/"}
{"id": "abstain-k8s", "query": "deploy the helm chart to kubernetes", "expected": []}
```

- `expected` lists knowledge **keys** that should appear in the top-k. An empty list tests abstention: nothing should be retrieved.
- `path` (optional) scopes retrieval the way a hook would for a file being edited.
- Write queries the way a developer would actually phrase them, not by copying the knowledge title.

Run:

```bash
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --json eval engineering-intelligence/evals/<name>.jsonl --k 5
```

Exit code `2` means the run is below threshold (recall@k < 0.8 or MRR < 0.6) or regressed by more than 0.05 against the previous stored run of the same dataset name.

`retrieval.example.jsonl` is a template. Its expected keys exist only once matching knowledge has been approved in your local store. Copy it to `retrieval.jsonl` once those keys exist.
