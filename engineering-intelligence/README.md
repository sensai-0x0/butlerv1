# butler-intelligence

Human-governed engineering memory for the coding agents that build Butler, stored in PostgreSQL ([ADR-0011](../docs/engineering-intelligence/adr/0011-memory-domain-separation-and-a-governed-engineering-memory-h.md)). It is development-time tooling and is **a separate domain from the product's user memory** in `Butler.app`: different store, access control and retention.

```
capture (hooks) → reflect (session) → propose (candidate) → approve (human) → retrieve (context) → evaluate (metrics)
```

- **Nothing an agent proposes is retrievable until a named human approves it.**
- Captures metadata only: tool, repo-relative path, redacted command verb, outcome, and test counts. It never stores file contents, diffs, tool output, or transcripts.
- Hooks stay stdlib-only and offline: they write a local session journal and read a validated knowledge snapshot. Only the CLI and its background flush worker talk to Postgres (`psycopg`).

## Memory hierarchy

One governed model with typed memories and separate scopes (`domain/memory.py`). The full explanation, for people and agents, is [docs/engineering-intelligence/memory-hierarchy/README.md](../docs/engineering-intelligence/memory-hierarchy/README.md).

| Tier | Type | Scope | Store | Leaves by |
|---|---|---|---|---|
| working | task_state | engineering_session | `.butler-intelligence/journal/<session>.jsonl` | flushed, then deleted (30-day cap) |
| episodic | episodic | engineering_session | `butler_intel.episodes` | 30-day retention |
| reflective | episodic (derived) | engineering_session | `butler_intel.reflections` | append-only |
| candidate | hypothesis | engineering_shared | `butler_intel.hypotheses` (+ `hypothesis_notes`) | investigated, then a human approves or rejects |
| knowledge | semantic / procedural / normative | engineering_shared | `butler_intel.semantic_facts` / `procedures` / `norms` (union: `knowledge_versions`) | superseded or retired, never deleted |
| working (tasks) | task_state | engineering_session | `butler_intel.tasks` | done, interrupted, abandoned (14 d) or expired (30 d) |
| phase | semantic (consolidated) | engineering_shared | `butler_intel.phase_reviews` | append-only |

Three loops move memory through the tiers ([ADR-0013](../docs/engineering-intelligence/adr/0013-three-memory-loops-fast-decisions-session-lessons-phase-insi.md)): **fast** (every turn: the model's structured decisions, shown back in-session), **session** (session end: flush, reflect, propose) and **phase** (milestone complete: `consolidate` finds cross-session insights).

Every record also has a UUID core row in `butler_intel.memory_records` (type, scope, authority, lifecycle), and typed `memory_links` relate records (evidence for/against, promoted to, supersedes, derived from, produced). ADRs and rules are mirrored read-only into `normative_sources`. See [ADR-0026](../docs/engineering-intelligence/adr/0026-engineering-memory-as-typed-records-with-links-authority-fir.md).

Only the knowledge tier is retrieved into context, after the accepted ADRs and in-force rules that match, with ⚠ notes on contested or outdated items. The database enforces the rules too: knowledge and candidate content is immutable, approvals and audit rows are append-only, agent-named reviewers are refused, product scopes are refused, and the roles `butler_intel_agent` / `butler_intel_reviewer` separate proposing from approving.

```
hooks ── journal (working) ──► butler-intel flush ──► Postgres (episodic → reflective → candidate)
hooks ◄── knowledge-snapshot.json ◄── export ◄── Postgres (knowledge) ◄── human approve
```

## Layout

| Package | Responsibility |
|---|---|
| `domain/` | Frozen dataclasses: `Experience`, `Reflection`, `KnowledgeCandidate`, `KnowledgeItem`, `Evidence`, `ApprovalDecision`, `EvalCase`/`EvalReport` |
| `application/` | Use cases: capture, retrieve, reflect, propose, approve/reject, supersede/retire, evaluate |
| `storage/` | `ports.py` (repository protocols), `postgres/` (psycopg adapter, checksummed migrations, `tsvector` prefilter), `memory.py` (in-process adapter for tests), `journal.py` (working memory), `snapshot.py` (hook-readable approved knowledge), `legacy_sqlite.py` (one-shot import) |
| `ingestion/` | Claude Code hook payloads, git log, test results (JUnit and runner summaries), `redaction.py` (`redact` is broad and lossy for captured text; `contains_secret` decides guard denials, so it is high-precision: known token formats, URL passwords, or a credential-named assignment to a literal — never code like `getToken()` or `process.env.X`) |
| `retrieval/` | `lexical.py` (BM25), `ranking.py` (lexical, confidence, scope, recency), `context_builder.py` (bounded, labelled block) |
| `evaluation/` | JSONL datasets, recall@k, precision@k, MRR, threshold and regression gate |
| `governance/` | Policy validation, the human-only approval state machine, provenance, versioning |

## Usage

```bash
export BUTLER_INTEL_DATABASE_URL="postgresql://$USER@localhost:5432/butler_intel"   # see the runbook
cd engineering-intelligence && uv sync --group dev
uv run butler-intel init            # migrate + write the snapshot
uv run butler-intel import-sqlite   # once, if you have a pre-Postgres store
```

| Command | Who | Purpose |
|---|---|---|
| `retrieve "<query>" [--path P] [--context] [--agent A]` | anyone | Authority first, then approved knowledge; `--context` prints exactly what hooks inject; `--agent` adds that specialist's memory |
| `propose --key --kind --title --body --evidence kind:ref [--scope P] [--supersedes] [--agent A]` | agents and humans | File a candidate (`--agent`: specialist-only memory; never rules or decisions) |
| `supersede <key> --title --body --evidence` | agents and humans | Propose a new version of active knowledge |
| `candidates [--status pending\|approved\|rejected\|all] [--verbose]` | humans | Review queue |
| `approve/reject <candidate-id> --rationale "..."` | **humans only** (the guard asks for each; reviewer = OS account) | Decide |
| `retire <key> --rationale "..."` | **humans only** (the guard asks; reviewer = OS account) | Remove from retrieval; history is kept |
| `knowledge [--key K] [--verbose]` | anyone | Active items, or one key's lineage |
| `reflect <session-id> [--no-propose]` | anyone | Session summary plus candidates |
| `eval <dataset.jsonl> [--k 5] [--no-persist]` | CI and humans | Retrieval gate; exits 2 on failure or regression |
| `health [--session S]` | anyone | Tool failure rate, guard denials, test pass rate |
| `ingest-tests <junit.xml> --suite S` / `ingest-git` | CI and humans | Record external signals |
| `prune [--days 30]` | anyone | Experience retention |
| `init` | anyone | Migrate the database and refresh the snapshot |
| `memory` | anyone | Every tier of the hierarchy with counts |
| `flush [--session S] [--checkpoint]` | hooks (detached) and humans | Journal → Postgres, reflect, prune, refresh snapshot |
| `snapshot` | anyone | Re-export approved knowledge for hooks |
| `import-sqlite [path]` | humans | One-shot, idempotent import of the legacy SQLite store |
| `decide "<decision>" [--reason R] [--alt A] [--durable]` · `decide --ack ID` · `decide --reverse ID --reason R` | agents | Fast loop; session journal only, no database needed |
| `decisions [--session S]` | anyone | This session's decisions and their status |
| `consolidate --phase P [--since ISO] [--by NAME]` | agents and humans, at milestone completion | Phase loop: cross-session insights and candidates |
| `phase-reviews [--phase P] [--verbose]` | anyone | Past phase reviews |
| `hypothesis investigate\|support\|refute\|result\|evidence\|notes …` | agents and humans | Hypothesis lifecycle; never approves |
| `task start\|block\|resume\|checkpoint\|done\|abandon …` · `tasks` | agents | Task-state memory; unfinished tasks are shown at session start |
| `normative sync\|list` | anyone | Mirror ADRs and rules into the read-only register (`init` syncs too) |
| `check` · `check-files` | anyone, CI | Memory integrity (store + files / files only); exits 2 on any error |
| `eval-memory <dataset.jsonl> [--no-persist]` | CI and humans | Memory eval: authority, conflicts, staleness, provenance, regressions; exits 2 on failure |
| `export-ocel <file> [--since ISO]` | humans | Episodes as an OCEL 2.0 SQLite log for process mining |

## Configuration

| Env var | Default | Meaning |
|---|---|---|
| `BUTLER_INTEL_DATABASE_URL` | unset | PostgreSQL URL for the CLI and worker (never printed; prefer `~/.pgpass` for passwords) |
| `BUTLER_INTEL_HOME` | `<repo>/.butler-intelligence` | Journal, snapshot and worker log (gitignored, `0700`) |
| `BUTLER_INTEL_DISABLED` | unset | `1` turns capture and retrieval hooks off (guards stay on) |
| `BUTLER_HOOKS_DISABLED` | unset | `1` turns every Butler Claude Code hook off |
| `BUTLER_INTEL_MAX_CONTEXT_CHARS` | `2000` | Injected context budget (max 8000) |
| `BUTLER_INTEL_TOP_K` | `5` | Items per retrieval (max 20) |
| `BUTLER_STOP_ENFORCE` | unset | `1` makes `stop_check.py` block once when guarded edits lack a test run |

## Development

```bash
cd engineering-intelligence
uv run --group dev pytest --cov            # coverage gate: 80%; Postgres tests start a private cluster
                                           # (needs initdb) or use BUTLER_INTEL_TEST_DATABASE_URL
uv run --group dev ruff check src tests
uv run --group dev ruff format src tests
```
