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
uv run --project engineering-intelligence butler-intel --json eval engineering-intelligence/evals/<name>.jsonl --k 5
```

Exit code `2` means the run is below threshold (recall@k < 0.8 or MRR < 0.6) or regressed by more than 0.05 against the previous stored run of the same dataset name.

`retrieval.example.jsonl` is a template. Its expected keys exist only once matching knowledge has been approved in your local store. Copy it to `retrieval.jsonl` once those keys exist.

# Memory eval datasets

Retrieval recall is not enough: memory must also be **current**, **honest about conflicts** and **traceable**. `butler-intel eval-memory` scores what an agent actually sees for a query (authoritative ADRs and rules first, then approved memory with its ⚠ notes), built by the same code that builds hook context.

```json
{"id": "conflict-x", "category": "conflict", "query": "where does engineering memory live", "required": ["ADR-0011"], "forbidden": ["ADR-0023"]}
{"id": "contested-y", "category": "conflict", "query": "bridge socket", "warnings": {"rule/bridge-socket": "contested"}}
```

- `category`: `retrieval`, `authority`, `conflict`, `staleness`, `provenance` or `regression`.
- `required`: refs that must be shown: `ADR-NNNN`, a rule path such as `.claude/rules/macos.md`, or a knowledge key.
- `forbidden`: refs that must never be shown as guidance: proposed, superseded or deprecated sources, retired keys.
- `warnings`: `{knowledge key: text}`. The shown item must carry a ⚠ note containing that text (contested, a revision under review, citing a superseded ADR).
- `path` and `agent` (optional) scope retrieval like a hook or a specialist agent would.

Scores per case: `required_recall`, `forbidden_clean`, `conflict_detection`, and `provenance_integrity` (every shown item comes from an approved hypothesis with evidence). The run fails (exit `2`) when a mean falls below its threshold (0.8 for recall, 1.0 for the rest), when any `regression` case fails, or when a metric drops more than 0.05 against the previous run of the same dataset.

```bash
uv run --project engineering-intelligence butler-intel normative sync
uv run --project engineering-intelligence butler-intel --json eval-memory engineering-intelligence/evals/memory.jsonl
```

`memory.jsonl` uses only this repository's ADRs, so it passes on any synced store (a test enforces it). Add a case when you accept, supersede or deprecate an ADR, or when a memory bug is fixed (category `regression`).
