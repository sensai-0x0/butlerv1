# Logging across the monorepo

Read this before adding a log line in any language, or when you can't follow one request across the app, the runtime and the extension. Butler's rule everywhere: **logs carry shape, not content.** That means counts, durations, error types, IDs and enums. It never means prompts, completions, page text, note text, file paths, URLs, bridge payloads or credentials (`.claude/rules/security.md`).

## One event shape, native transport per language

Every surface emits the same logical event, using its platform's own logger:

| Field | Meaning | Example |
|---|---|---|
| `ts` | Timestamp, added by the transport | — |
| `level` | `debug` · `info` · `warning` · `error` (the same names as `config/schema.json`) | `warning` |
| `surface` | `mac` · `bridge-host` · `runtime` · `supervisor` · `chrome` · `intel` | `runtime` |
| `component` | Swift `Logger` category / Python module / TS module | `intelligence-runtime` |
| `event` | Stable snake_case name, not a sentence | `provider_retry` |
| `env`, `version` | Environment and build | `staging`, `0.4.0` |
| `tx_id` | One logical model transaction, reused across tool rounds. It is the LangSmith trace ID (`trace_contract.py`, `ModelTraceMetadata.schema.json`). | UUID |
| `request_id` | One runtime request, or the `id` of one bridge envelope | UUID |
| `session_id` | Conversation or Studio session, where one exists | UUID |
| shape fields | Allow-listed scalars only: `count`, `latency_ms`, `code`, `error_class`, `provider`, `model`, `attempt`, … | `latency_ms=812` |

| Surface | Mechanism today | Where |
|---|---|---|
| Swift (Butler.app, bridge host) | `os.Logger(subsystem: "com.metacogna.butler", category: <module>)`, one logger per file, interpolations explicitly `privacy: .public` and shape-only | e.g. `ButlerMacHost/App/ButlerAppDelegate.swift` |
| Python runtime | `butler_runtime.diagnostics`: JSON lines on **stderr** (stdout carries protocol frames), restricted to `ALLOWED_KEYS` and scalars of 64 characters or fewer. The level comes from `--log-level`. | `core/intelligence/src/butler_runtime/diagnostics.py` |
| Model traces | LangSmith via `observability/`. Development only, content excluded unless opted in, `tx_id` as trace ID. Release builds never trace (ADR-0018). | `observability/tracing.py`, `langsmith_sink.py` |
| Supervisor, mlOps, dev CLIs | Ad hoc `sys.stderr.write` / `logging.basicConfig` | `butler_supervisor/cli.py`, `mlOps/butler_ml/train.py` |
| Chrome extension | `src/lib/log.ts` `createLogger(level)`: `debug`/`info`/`warn`/`error` with a `[butler]` prefix, errors reduced to `.message`. It writes to the service-worker DevTools console only: no network and no telemetry. | `core/chrome/workflow-mirror/src/lib/log.ts` |
| Agent hooks | `[butler-hook]` lines on stderr, plus the local session journal that is later flushed to engineering memory | `.claude/hooks/common.py` |

## Levels come from config

`config/*.yaml` `logging.runtime` / `logging.chrome` set the thresholds:

| Environment | Runtime | Chrome |
|---|---|---|
| development | `debug` | `debug` |
| staging | `info` | `info` |
| production | `warning` | `warning` |

Butler.app passes the runtime level as `--log-level`, and Chrome selects its level by build mode. Swift's unified log has no runtime threshold: use `.debug` for chatty events, which macOS discards unless you stream them. See [environments.md](environments.md).

## Reading the logs

```sh
log stream --level debug --predicate 'subsystem == "com.metacogna.butler"'          # all of Butler.app
log stream --predicate 'subsystem == "com.metacogna.butler" && category == "runtime"'
uv run python -m butler_runtime --provider fake --log-level debug                    # runtime alone, JSON on stderr
```

For Chrome, open `chrome://extensions` → Butler → "service worker" → Console.

## Redaction lives in four places, with one rule

- Python `diagnostics.ALLOWED_KEYS` and its scalar cap.
- Python `observability/tracing.py`: content only with `include_content`.
- Engineering-intelligence `ingestion/redaction.py` `redact()` and `SECRET_PATTERNS`. The hooks guard, the security audit and `build_config.py` reuse these patterns.
- Swift: shape-only interpolation reviewed in code review.

When you add a field, add it to the allow-list first, then log it.

## Gaps and follow-ups (not implemented yet)

1. **Runtime stderr is discarded.** `RuntimeProcess.swift` drains the runtime's stderr and drops it, so `--log-level` has no effect inside the app until this is fixed. Parse the JSON lines and re-emit them through `Logger(category: "runtime")`. Bound line length and keep only allow-listed keys.
2. **No correlation IDs outside Python.** Log `tx_id`/`request_id` in `IntelligenceRuntimeController` and `RuntimeConnection` (Swift) and in `background/bridge.ts` (bridge envelope `id`), so one request can be followed across processes.
3. **Shared allow-list.** Publish the field table above as `shared/schemas/logging/LogEvent.schema.json`. Generate Python `ALLOWED_KEYS` and a Swift/TS mirror from it.
4. **`ButlerLog` helper (Swift).** A thin wrapper that only accepts typed shape fields. Values default to `.private` and must be explicitly marked `.public`.
5. **Supervisor and dev CLIs** should use the `diagnostics` pattern and a `--log-level` flag instead of ad hoc stderr writes.
