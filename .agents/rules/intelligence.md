# Product Intelligence Runtime Rules (`butler_runtime`)

Applies to `core/intelligence/`, `core/macos/Sources/ButlerIntelligenceHost/`, and `shared/schemas/runtime/`. Decisions: ADR-0001 to ADR-0004 in `docs/adr/`; every ADR number in this file refers to that series. Design: `docs/intelligence-runtime/`.

This is Butler's **product** runtime, the LLM layer Butler uses with its users. It is not the dev-time engineering intelligence (`engineering-intelligence/`, `butler_intelligence`). The two never import each other, share storage, or share credentials.

## 1. Authority boundary
- **Swift is the authority.** `Butler.app` owns OS access, consent, Keychain credentials, `EncryptedStore`, and tool execution. The runtime proposes; Swift disposes.
- The runtime **never** opens the database, reads files outside its package, spawns processes, or executes tools. It reaches the host only through these RPC methods: `host.credentials.get`, `host.memory.search`, `host.tool.propose`. It must never import `butler_supervisor` (ADR-0007); the Supervisor sees the runtime only through Swift and through in-process experiments.
- Tool authority stays in the Swift `ToolRegistry` → `SafeValidator` → `ActionRunner` gate. There is no tool registry in Python. Models may propose only `PermissionBroker.modelProposable` (`memory.search`, `goals.create`), and a tool joins that list only together with an executor in `ToolProposalBroker`. `memory.promote` is human-only and never model-proposable. Since S3 (ADR-0008, still Proposed), `memory.note.propose` is on the list too. It is offered only when the person has turned learning on, and nothing is stored until they approve it in the Lessons section.
- The runtime calls only the `host.*` features the host advertised in `runtime.hello`.
- The runtime is untrusted too. Butler for Mac validates every result against the request it sent (request id, offered tools, structured output), refuses `host.*` calls before the handshake, caps them, and grants credentials only while a model call it started is pending.
- Model output is untrusted. Structured output is schema-validated. On failure, return `schema_violation` and never pass unvalidated JSON through.

## 2. Transport
- Stdio only: 4-byte little-endian `uint32` length prefix + UTF-8 JSON. Frames must be non-zero and at most 1 MiB. Each frame is a `RuntimeEnvelope` (`shared/schemas/runtime/RuntimeEnvelope.schema.json`).
- **Stdout carries frames only.** Never call `print()` in `butler_runtime`. Diagnostics go to stderr through `butler_runtime.diagnostics`.
- No network listeners of any kind. The runtime's only outbound network use is the provider HTTPS call, and only while cloud-inference consent is on.
- Malformed frames get an `invalid_request` error (when an id is recoverable) or are dropped and counted. The loop never crashes.

## 3. Credentials and privacy
- Keys never reach argv, env, disk, or logs. The runtime gets them per call through `host.credentials.get`, holds them in memory for that call only, and never caches them.
- The supervisor spawns the runtime with a scrubbed environment: an allow-list of variables, with no inherited `*_API_KEY`.
- Logs and traces carry shape, not content: ids, model, prompt version, token counts, latency, and error class. Never log prompts, completions, context snippets, or keys.
- Cloud inference is off by default behind its own consent. Revoking it cancels in-flight calls (consent generation bump).
- Conversations are ephemeral by default (D3). Only Butler-side metadata persists unless the user saves the conversation.

## 4. Developer tracing (ADR-0005)
- LangSmith tracing is **developer-only and off by default**, compiled out of release builds, and requires cloud-inference consent like any other egress. It turns on only with `--langsmith-project`. The key is never on disk in plaintext: the runtime asks for it over `host.credentials.get`, and `CredentialBroker` reads it from the Keychain only when the launch enabled dev tracing. Release builds never pass these flags.
- Traces are **shape-only by default**: counts, Butler tool names, finish reason, token usage, and latency. Prompts, completions, tool arguments, and context are sent only with `--langsmith-include-content`.
- Tracing must never affect a model call. Sink errors are logged by class name and swallowed. Use only the explicit `langsmith.Client`; never configure tracing from `LANGSMITH_*` environment variables.
- `EncryptedStore` trace records (P7.1) remain the source of truth, and LangSmith is a convenience view.

## 5. Provider abstraction
- Butler owns canonical conversation state and sends the budgeted history on every call. Never rely on provider-side conversation storage.
- Adapters keep provider differences in `ModelCapabilities`. Don't flatten them.
- Retries apply only to `provider_rate_limited` and `provider_unavailable`, with jittered backoff and bounded attempts.
- Call sites use named model profiles (`chat.default`, `summarize.fast`, `extract.structured`, `reason.deep`), never hardcoded model ids. Tier selection (fast, standard, deep) belongs to `runtime/model_router.py` and `runtime/complexity.py` (ADR-0006), and model ids live only in the tier table.

## 6. Verification
```bash
cd core/intelligence && uv run --group dev pytest --cov && uv run --group dev ruff check src tests
python3 shared/schemas/validate_fixtures.py
python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests
```
Tests are deterministic: use the fake provider or a mocked HTTP transport, with no live network in CI.
