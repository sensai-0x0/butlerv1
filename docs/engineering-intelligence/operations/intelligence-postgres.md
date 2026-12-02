# Engineering memory on PostgreSQL

Use this when setting up agent memory on a new machine, moving an old SQLite store across, sharing memory between developers, or when `butler-intel` says it cannot reach the database. The design is [ADR-0011](../adr/0011-memory-domain-separation-and-a-governed-engineering-memory-h.md). This is the **engineering** store only; Butler.app's user memory stays in its encrypted local store ([memory-model.md](../memory-model.md)).

## How the pieces fit

```
 Claude Code hooks (stdlib, offline)          butler-intel (CLI + flush worker, psycopg)
 ┌───────────────────────────────┐            ┌──────────────────────────────────────┐
 │ write  .butler-intelligence/  │  flush ──► │ PostgreSQL  schema butler_intel       │
 │        journal/<session>.jsonl│            │  experiences · reflections            │
 │ read   knowledge-snapshot.json│ ◄── export │  candidates · approvals · knowledge   │
 └───────────────────────────────┘            │  audit_events · memory_hierarchy view │
                                              └──────────────────────────────────────┘
```

Hooks never connect to the database. At session start, session end and pre-compact they start `butler-intel flush` in the background, which moves journals in, reflects, proposes candidates, prunes, and rewrites the snapshot.

## 1. Set up a local database

```sh
brew install postgresql@16 && brew services start postgresql@16
createdb butler_intel
export BUTLER_INTEL_DATABASE_URL="postgresql://$USER@localhost:5432/butler_intel"   # add to your shell profile
cd engineering-intelligence && uv sync --group dev
uv run butler-intel init        # migrates, prints backend facts (never the password), writes the snapshot
uv run butler-intel memory      # every tier with counts
```

Only `BUTLER_INTEL_DATABASE_URL` selects the database; a generic `DATABASE_URL` is ignored on purpose. Put passwords in `~/.pgpass` (mode `0600`) rather than in the URL. Done when `init` lists both migrations and `memory` shows `"backend": "postgres"`.

## 2. Move an existing SQLite store across (once)

```sh
uv run butler-intel import-sqlite                       # reads $BUTLER_INTEL_HOME/intelligence.sqlite3
uv run butler-intel import-sqlite /path/to/intelligence.sqlite3
```

The import is read-only on the source, runs in one transaction, keeps ids, versions, provenance and approvals, and skips rows already present, so it is safe to repeat. If the database refuses a row (for example an approval recorded under an agent name, which the old store did not check), nothing is written and the error names the rule. If the source says it cannot be opened, close any process still using it so SQLite can checkpoint its WAL, then retry. After a successful import, keep the old file until you have checked `butler-intel knowledge`, then delete it.

## 3. Share memory between developers (optional)

A shared server is where the role split matters. Migrations create two `NOLOGIN` group roles:

| Role | May |
|---|---|
| `butler_intel_agent` | insert experiences, reflections, candidates and eval reports; read knowledge |
| `butler_intel_reviewer` | everything above, plus decide candidates and write knowledge |

```sql
CREATE ROLE alex_agent LOGIN PASSWORD '…' IN ROLE butler_intel_agent;     -- hooks' flush worker
CREATE ROLE alex LOGIN PASSWORD '…' IN ROLE butler_intel_reviewer;        -- approve/reject/retire
```

Point `BUTLER_INTEL_DATABASE_URL` at the agent login for day-to-day work and use the reviewer login only when reviewing. Never give agents a superuser or the reviewer role: the database then refuses an agent-made approval even if a script skips the CLI. If the migrator lacked `CREATEROLE`, migration `0002` logs a warning; an admin re-runs its final `DO $$ … $$` block.

Supabase is shelved for now. When it is picked up, the same URL variable, schema and roles apply; enable SSL with `?sslmode=require`.

## 4. Back up and restore

```sh
pg_dump --format=custom --schema=butler_intel "$BUTLER_INTEL_DATABASE_URL" > butler-intel-$(date +%F).dump
pg_restore --clean --if-exists --no-owner --dbname "$BUTLER_INTEL_DATABASE_URL" butler-intel-YYYY-MM-DD.dump
uv run butler-intel snapshot     # hooks read the snapshot, so refresh it after a restore
```

Done when `butler-intel memory` shows the counts you expect and `butler-intel eval evals/<dataset>.jsonl --no-persist` passes.

## 5. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `BUTLER_INTEL_DATABASE_URL is not set` | No database configured | Step 1. Hooks keep journalling meanwhile; nothing is lost. |
| `cannot reach user@host:port/db: OperationalError` | Server down, wrong port, or auth | `pg_isready`; check `~/.pgpass`. Run `butler-intel flush` once it is back. |
| Hooks inject no knowledge | Snapshot missing or failed its digest check | `butler-intel snapshot`. A tampered or malformed snapshot is ignored by design. |
| `migration … changed after it was applied` | A migration file was edited | Restore the file; put the change in a new numbered migration. |
| `database refused the operation: knowledge … is immutable` | Something tried to edit history | Propose a superseding version (`butler-intel supersede`). |
| Journals pile up in `.butler-intelligence/journal/` | The flush worker cannot run | Check `.butler-intelligence/worker.log`, then `uv run butler-intel flush`. Journals older than 30 days are deleted regardless. |

## Running the tests

`uv run --group dev pytest --cov` starts a private, socket-only Postgres cluster when `initdb` and `pg_ctl` are installed (Homebrew `postgresql@16` works). To use an existing server instead (CI does), set `BUTLER_INTEL_TEST_DATABASE_URL` to a role that may create databases and roles. Without either, Postgres tests are skipped and the coverage gate fails, which is intended.
