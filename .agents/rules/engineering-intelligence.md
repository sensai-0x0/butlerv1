# Engineering Intelligence Rules (Butler agent memory)

Applies to `engineering-intelligence/`, `.claude/hooks/`, and any agent that reads or writes project memory. This is Butler's *development-time* memory for coding agents — it is separate from, and must never share storage with, the product's user-facing learning store in `Butler.app`.

## 1. Lifecycle: capture → reflect → propose → approve → retrieve → evaluate
- **Capture** (hooks): metadata only — event, tool, repo-relative path, redacted command verb, outcome, test counts. Never file contents, diffs, tool output, transcripts, or full prompts.
- **Reflect** (session end / pre-compact): deterministic heuristics summarize the session and may file **candidates**.
- **Propose**: agents may propose candidates with ≥1 evidence pointer (`experience:`, `test:`, `commit:`, `file:`, `doc:`, `human:`).
- **Approve**: only a named human. Identities starting with `agent:`, `subagent:`, `claude`, or `hook:` are refused by policy. An agent must never run `butler-intel approve|reject|retire` on its own initiative.
- **Retrieve**: only `active`, approved knowledge with confidence ≥ 0.3 is ever injected into context, labelled as guidance, bounded by `BUTLER_INTEL_MAX_CONTEXT_CHARS` (default 2000).
- **Evaluate**: retrieval quality is gated by JSONL datasets in `engineering-intelligence/evals/` (recall@k, MRR) with regression detection across runs.

## 2. Versioning & provenance
- One active version per key. Changing knowledge = propose with `--supersedes` → human approves → old version becomes `superseded` with a back-link. Removal = `retire` (human, with rationale). Nothing is deleted.
- Every item stores proposer, approver, source session, candidate id, and a content hash.

## 3. Privacy & storage
- Database: `.butler-intelligence/intelligence.sqlite3` (gitignored, dir `0700`, file `0600`). Override with `BUTLER_INTEL_HOME`.
- All text passes `ingestion/redaction.py` (secrets, emails, home paths, URL queries) before persistence; candidates that still contain secret-shaped strings are rejected.
- Experiences expire after 30 days (pruned at session start). Knowledge does not expire; it is retired.
- Runtime is **stdlib-only** so hooks run without a virtualenv. Dev tooling (pytest, ruff) lives in the `dev` dependency group.

## 4. Hook contract
- Hooks fail open: an exception logs to stderr and exits 0. Only `pre_tool_guard.py` denies/asks, and it never emits `allow`.
- Kill switches: `BUTLER_INTEL_DISABLED=1` (capture/retrieval off, guards on), `BUTLER_HOOKS_DISABLED=1` (all hooks off).
- `stop_check.py` is advisory unless `BUTLER_STOP_ENFORCE=1`, and never blocks twice in a row.
- Keep each hook under ~200 ms; heavy work belongs in the CLI, not in a hook.

## 5. Verification
```bash
cd engineering-intelligence && uv run --group dev pytest --cov && uv run --group dev ruff check src tests
```
