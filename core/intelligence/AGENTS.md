# AGENTS.md — `core/intelligence` (`butler_runtime`)

Butler's **product** intelligence runtime: a Python sidecar that Butler for Mac spawns and supervises over stdio. It inherits the root [AGENTS.md](../../AGENTS.md) and [.agents/rules/intelligence.md](../../.agents/rules/intelligence.md). Decisions are recorded in ADR-0001 to ADR-0004 in `docs/adr/` (every ADR number here refers to that series), and the design is in `docs/intelligence-runtime/`.

## Layout
| Path | Owns |
|---|---|
| `api/messages.py`, `api/events.py`, `api/methods.py`, `api/errors.py` | Pydantic v2 mirrors of `shared/schemas/runtime/` (camelCase on the wire, frozen, `extra=forbid`) |
| `api/envelope.py`, `api/framing.py` | Envelope validation, and the 4-byte LE length-prefixed frame codec (1..1 MiB) |
| `api/server.py`, `api/host_client.py` | Frame loop, dispatch, deadlines, cancellation, and calls back to the host |
| `providers/` | `ModelProvider` protocol, `fake` (tests), `anthropic` (D1), retries, structured-output validation |
| `runtime/model_router.py` | Named profiles (`chat.default`, `extract.structured`) → provider + model |
| `observability/`, `providers/traced.py` | Developer-only LangSmith tracing (ADR-0005). Shape-only by default, and the SDK is the optional `tracing` extra. |
| `dev_call.py` | Developer-only harness. It is never spawned by Butler for Mac. |

## Rules
- **Never `print`, and never write to `sys.stdout`.** `__main__` moves the real stdout to a private fd for frames. Use `butler_runtime.diagnostics.log` (stderr, allow-listed scalar fields only).
- **Never import `butler_intelligence`** (enforced by `tests/test_isolation_and_hygiene.py`).
- **No keys from env or disk.** Providers get keys through `CallContext.credentials`, which calls `host.credentials.get` once per call.
- **No effects.** Tool calls are proposals that are returned to Swift. Don't add a tool registry here.
- A schema change goes into `shared/schemas/runtime/` first, then these mirrors, then the fixtures, in one change.

## Commands
```sh
cd core/intelligence
uv sync --group dev
uv run --group dev pytest --cov                  # 80% gate
uv run --group dev pytest tests/test_server.py -k cancel_mid_stream   # single test
uv run --group dev ruff check src tests
uv run python -m butler_runtime --provider fake  # speaks frames on stdio
```
