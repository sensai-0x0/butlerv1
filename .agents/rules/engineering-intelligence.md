# Engineering Intelligence Rules (Butler agent memory)

Applies to `engineering-intelligence/`, `.claude/hooks/`, and any agent that reads or writes project memory. This is Butler's *development-time* memory for coding agents — it is separate from, and must never share storage with, the product's user-facing learning store in `Butler.app`.

## 0. Three loops (ADR-0013)
- **Fast (every turn):** record real decisions with `butler-intel decide "<decision>" --reason … [--alt …] [--durable]`; `--ack` when confirmed, `--reverse <id> --reason …` when you change course. The prompt hook shows them back to you; stay consistent or reverse explicitly. Structured text only, never raw model output.
- **Session (session end):** automatic. Reversed decisions become pitfall candidates; durable decisions that held become decision candidates.
- **Phase (milestone complete):** run `butler-intel consolidate --phase <milestone>` (skill `butler-phase-review`) and report the insights and candidates to the user. Never approve them.

## 1. Lifecycle: capture → reflect → propose → approve → retrieve → evaluate
- **Capture** (hooks): metadata only — event, tool, repo-relative path, redacted command verb, outcome, test counts. Never file contents, diffs, tool output, transcripts, or full prompts.
- **Reflect** (session end / pre-compact): deterministic heuristics summarize the session and may file **candidates**.
- **Propose**: agents may propose candidates with ≥1 evidence pointer (`experience:`, `test:`, `commit:`, `file:`, `doc:`, `human:`).
- **Approve**: only a named human. Identities starting with `agent:`, `subagent:`, `claude`, or `hook:` are refused by policy. An agent must never run `butler-intel approve|reject|retire` on its own initiative. When the user asks, the PreToolUse guard still makes them accept each decision, and the reviewer is always the OS account running the CLI (there is no `--reviewer` flag). The guard denies direct access to the store (`psql`/`sqlite3` on it, or writing `.butler-intelligence/`, whose knowledge snapshot is injected as approved knowledge).
- **Retrieve**: only `active`, approved knowledge with confidence ≥ 0.3 is ever injected into context, labelled as guidance, bounded by `BUTLER_INTEL_MAX_CONTEXT_CHARS` (default 2000).
- **Evaluate**: retrieval quality is gated by JSONL datasets in `engineering-intelligence/evals/` (recall@k, MRR) with regression detection across runs.

## 2. Versioning & provenance
- One active version per key. Changing knowledge = propose with `--supersedes` → human approves → old version becomes `superseded` with a back-link. Removal = `retire` (human, with rationale). Nothing is deleted.
- Every item stores proposer, approver, source session, candidate id, and a content hash.

## 3. Privacy & storage (ADR-0011)
- **Memory hierarchy:** working (local session journal) → episodic (`experiences`) → reflective (`reflections`) → candidate (hypothesis) → knowledge (semantic / procedural / normative). Scopes are `engineering_session` and `engineering_shared` only; product memory belongs to Butler.app and must never be written here.
- **System of record:** PostgreSQL, schema `butler_intel`, selected only by `BUTLER_INTEL_DATABASE_URL`. Never print or log the URL; the CLI reports `user@host:port/db` only. Local files stay in `.butler-intelligence/` (gitignored, dir `0700`, files `0600`; override with `BUTLER_INTEL_HOME`): `journal/`, `knowledge-snapshot.json`, `worker.log`.
- **Hooks never connect to the database.** They write the journal and read the snapshot; `butler-intel flush` (started detached by hooks) moves data in and refreshes the snapshot.
- The database enforces governance too: immutable knowledge and candidate content, append-only approvals and audit, agent-named reviewers refused, and roles `butler_intel_agent` / `butler_intel_reviewer`. Never work around a refusal; propose a supersession instead.
- All text passes `ingestion/redaction.py` (secrets, emails, home paths, URL queries) before persistence; candidates that still contain secret-shaped strings are rejected.
- Experiences expire after 30 days (pruned at session start). Knowledge does not expire; it is retired.
- The **hook import path is stdlib-only** (domain, journal, snapshot, retrieval, redaction) so hooks run without a virtualenv; only the CLI and worker import `psycopg`. `tests/test_hooks_and_layering.py` enforces this.

## 4. Hook contract
- Hooks fail open: an exception logs to stderr and exits 0. Only `pre_tool_guard.py` denies/asks, and it never emits `allow`.
- Kill switches: `BUTLER_INTEL_DISABLED=1` (capture/retrieval off, guards on), `BUTLER_HOOKS_DISABLED=1` (all hooks off).
- `stop_check.py` is advisory unless `BUTLER_STOP_ENFORCE=1`, and never blocks twice in a row.
- Keep each hook under ~200 ms; heavy work belongs in the CLI, not in a hook.

## 5. Verification
```bash
cd engineering-intelligence && uv run --group dev pytest --cov && uv run --group dev ruff check src tests
# Postgres tests start a private cluster when initdb is installed, or use BUTLER_INTEL_TEST_DATABASE_URL.
uv run butler-intel check && uv run butler-intel eval-memory evals/memory.jsonl   # memory integrity and quality (exit 2)
```
