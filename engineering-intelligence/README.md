# butler-intelligence

Local-first, human-governed engineering memory for the coding agents that build Butler. It is development-time tooling and is **separate from the product's learning store** in `Butler.app`.

```
capture (hooks) → reflect (session) → propose (candidate) → approve (human) → retrieve (context) → evaluate (metrics)
```

- **Nothing an agent proposes is retrievable until a named human approves it.**
- Captures metadata only: tool, repo-relative path, redacted command verb, outcome, and test counts. It never stores file contents, diffs, tool output, or transcripts.
- The runtime is stdlib-only (Python ≥ 3.12, SQLite with optional FTS5), so Claude Code hooks import it straight from `src/` with no install.

## Layout

| Package | Responsibility |
|---|---|
| `domain/` | Frozen dataclasses: `Experience`, `Reflection`, `KnowledgeCandidate`, `KnowledgeItem`, `Evidence`, `ApprovalDecision`, `EvalCase`/`EvalReport` |
| `application/` | Use cases: capture, retrieve, reflect, propose, approve/reject, supersede/retire, evaluate |
| `storage/` | `database.py` (0600 file, WAL, forward-only migrations), `repositories/` (repository pattern), `search.py` (FTS5 prefilter with fallback) |
| `ingestion/` | Claude Code hook payloads, git log, test results (JUnit and runner summaries), `redaction.py` |
| `retrieval/` | `lexical.py` (BM25), `ranking.py` (lexical, confidence, scope, recency), `context_builder.py` (bounded, labelled block) |
| `evaluation/` | JSONL datasets, recall@k, precision@k, MRR, threshold and regression gate |
| `governance/` | Policy validation, the human-only approval state machine, provenance, versioning |

## Usage

```bash
# From the repo root, with no install:
PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence --help

# Or install the CLI into a venv:
cd engineering-intelligence && uv sync --group dev && uv run butler-intel --help
```

| Command | Who | Purpose |
|---|---|---|
| `retrieve "<query>" [--path P] [--context]` | anyone | Rank approved knowledge; `--context` prints exactly what hooks inject |
| `propose --key --kind --title --body --evidence kind:ref [--scope P] [--supersedes]` | agents and humans | File a candidate |
| `supersede <key> --title --body --evidence` | agents and humans | Propose a new version of active knowledge |
| `candidates [--status pending\|approved\|rejected\|all] [--verbose]` | humans | Review queue |
| `approve/reject <candidate-id> --reviewer <name> --rationale "..."` | **humans only** | Decide |
| `retire <key> --reviewer <name> --rationale "..."` | **humans only** | Remove from retrieval; history is kept |
| `knowledge [--key K] [--verbose]` | anyone | Active items, or one key's lineage |
| `reflect <session-id> [--no-propose]` | anyone | Session summary plus candidates |
| `eval <dataset.jsonl> [--k 5] [--no-persist]` | CI and humans | Retrieval gate; exits 2 on failure or regression |
| `health [--session S]` | anyone | Tool failure rate, guard denials, test pass rate |
| `ingest-tests <junit.xml> --suite S` / `ingest-git` | CI and humans | Record external signals |
| `prune [--days 30]` | anyone | Experience retention |

## Configuration

| Env var | Default | Meaning |
|---|---|---|
| `BUTLER_INTEL_HOME` | `<repo>/.butler-intelligence` | Database directory (gitignored, `0700`) |
| `BUTLER_INTEL_DISABLED` | unset | `1` turns capture and retrieval hooks off (guards stay on) |
| `BUTLER_HOOKS_DISABLED` | unset | `1` turns every Butler Claude Code hook off |
| `BUTLER_INTEL_MAX_CONTEXT_CHARS` | `2000` | Injected context budget (max 8000) |
| `BUTLER_INTEL_TOP_K` | `5` | Items per retrieval (max 20) |
| `BUTLER_STOP_ENFORCE` | unset | `1` makes `stop_check.py` block once when guarded edits lack a test run |

## Development

```bash
cd engineering-intelligence
uv run --group dev pytest --cov            # coverage gate: 80%
uv run --group dev ruff check src tests
uv run --group dev ruff format src tests
```
