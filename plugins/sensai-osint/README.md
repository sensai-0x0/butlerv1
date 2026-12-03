# sensai-osint

Governed, compounding OSINT investigations of named entities for Claude Code, admin-only, with an ethics hook.
Decision record: ADR-0024 (`docs/engineering-intelligence/adr/`). Rules for investigating people: [ETHICS.md](ETHICS.md).

## How it fits together

```
skills (7) ──▶ bin/sensai-osint ──▶ engine (lib/sensai_osint)
hooks: ethics_guard (PreToolUse/Bash, asks on grey areas)          │
       session_context (SessionStart, CLI path + rules)            ▼
   admin gate ─▶ case ─▶ ethics policy ─▶ sandboxed tool ─▶ screening ─▶ PostgreSQL entity graph
                 (basis, scope)  (deny | pause | allow)  (Seatbelt)   (drop | hold)  (sealed, audited)
                                                                             │
                     background cycles (orgs/infra only) ◀── trigger policy ◀┘──▶ workflow suggestions
```

| Skill | Does |
|---|---|
| `osint-case` | Open, inspect, close, delete cases (purpose, lawful basis, evidence, scope) |
| `osint-infrastructure` | DNS, WHOIS, CT logs, subfinder, amass, dnstwist, Shodan; nmap only in scope with approval |
| `osint-organisation` | Registrations, theHarvester email patterns, public document metadata (exiftool) |
| `osint-person` | Account presence (maigret, sherlock, holehe) and phone metadata — person cases only |
| `osint-pivot` | Compounding planner and playbooks; presenting pauses and held findings to the person |
| `osint-report` | Markdown/graph reports, cloud-safe export, workflow suggestions |
| `osint-tooling` | Inventory, install-on-first-use, Keychain keys, background collection, trigger evaluation |

Playbooks (`lib/src/sensai_osint/playbooks/*.toml`): `attack-surface`, `organisation-profile`, `person-due-diligence`, `self-exposure`.

## Install and first run

```sh
/plugin marketplace add <repo>/plugins          # local marketplace "butler-local"
/plugin install sensai-osint@butler-local
! <plugin>/bin/sensai-osint admin login           # the allow-listed admin sets a password on first login
<plugin>/bin/sensai-osint doctor
```

Requirements: macOS, PostgreSQL 16 (`brew install postgresql@16`), `uv`, Xcode command line tools (Touch ID helper is compiled on first use). The database is a dedicated cluster under `~/Library/Application Support/sensai-osint` listening on a private Unix socket only (no TCP).

## Security properties

- Admin-only: one allow-listed address (stored as a SHA-256 digest), scrypt password hash in `admin_users`, lockout after 5 failures, 12-hour session, revocable background token; tokens and keys live in the Keychain only.
- Person data (values of person-type entities, case purpose and evidence, observation attributes, raw tool output) is sealed per row with AES-256-GCM; entity keys are keyed HMACs; the audit log is append-only and hash-chained.
- Tools run under a Seatbelt profile: no shell, scrubbed environment, writes confined to a private working directory, no reads of keychains, SSH keys or browser and mail data.
- Cases stay until the admin deletes them (`case delete`, Touch ID); deletion keeps only the content-free audit trail.

## Development

```sh
cd plugins/sensai-osint/lib
uv sync --group dev
uv run --group dev pytest --cov     # starts a throwaway socket-only PostgreSQL cluster in /tmp
uv run --group dev ruff check src tests
```
