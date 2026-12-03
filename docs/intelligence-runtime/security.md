---
title: "Runtime security and privacy"
status: proposed
updated: 2026-12-02
---

# Runtime security and privacy

## Trust boundaries

| Boundary | Control |
|---|---|
| Swift ↔ runtime | stdio pipes only. Frames are schema-validated on both sides, and the 1 MiB cap is enforced before allocation. No network listener. |
| Runtime ↔ provider | HTTPS through the provider SDK, only while cloud-inference consent is on. |
| Model output ↔ Butler | Untrusted. Structured output is schema-validated, and tool calls are proposals that go through the `ToolRegistry` gate. |

## Credentials

- The app resolves one environment at launch. Debug builds default to `development` and may select `staging` or `production` with `BUTLER_ENV`; unknown values fail closed to `production`, and release builds are always `production`. Each environment has its own Keychain service (`com.metacogna.butler`, `.staging`, `.development`) and application-support directory, so keys, consent markers, and workflow state cannot cross.
- **Staging and production:** keys live only in the Keychain (`kSecAttrSynchronizable = false`), accounts `butler.provider.<name>.key` and `butler.dev.langsmith.key`, owned by `KeychainService`. No key is ever written in plaintext.
- **Development:** the app reads `.env` and then `.env.development` from the working directory and repository root (the later file wins), or a single file named by `BUTLER_DOTENV_FILE`. `DotenvCredentialStore` parses them in memory and exposes only `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, and `LANGSMITH_API_KEY` through the same per-call broker. Dotenv values are never copied into the runtime process environment, argv, logs, or Keychain. See [`.env.development.example`](../../.env.development.example).
- In every environment, `CredentialBroker` answers `host.credentials.get` only for the active provider while cloud consent is on (or the tracing key when dev tracing was enabled at launch), and audit-logs every decision as `provider=<name> outcome=<granted|denied|missing|keychain_error>`. The store behind the broker differs; the runtime contract does not.
- The runtime holds a provider key for the duration of one call. The LangSmith tracing key (developer builds only) is held in memory for the life of the process. Neither is ever written to disk or logged.
- The supervisor launches the runtime with a **scrubbed environment**: an allow-list of `PATH`, `HOME`, `TMPDIR`, `LANG`, `LC_ALL`, `LC_CTYPE`, `USER`, and `LOGNAME`, plus `PYTHONUNBUFFERED=1` and `PYTHONDONTWRITEBYTECODE=1`. Proxy, `ANTHROPIC_*`, and `LANGSMITH_*` variables are stripped. No `*_API_KEY` is inherited.

## Consent

- Cloud inference has its own off-by-default toggle (P3.2), separate from learning consent.
- Revoking it bumps the consent generation, cancels in-flight requests, and makes `host.credentials.get` fail with `policy_denied`.

## Logging

The runtime and supervisor log shape only: request id, method, model profile, provider and model, token counts, latency, and error class. They never log prompts, completions, context snippets, tool arguments, or keys. The Python logger writes to stderr, and a test asserts that a secret given to the runtime never appears in stderr. Butler.app forwards stderr to unified logging (category `runtime`, or `supervisor` for the Supervisor) only after `RuntimeLogForwarder` re-checks each line against the same allow-list; anything else is counted and dropped unlogged (docs/observability.md, O1).

## Developer tracing (ADR-0018)

LangSmith tracing is the runtime's only egress besides the provider call, and it also requires cloud-inference consent. Spans open only after the provider call starts, so a call refused for lack of consent sends nothing. Tracing is off by default, compiled out of release builds, needs an explicit project, gets its key through `CredentialBroker` (Keychain in staging/production, dotenv in development, only when the launch enabled dev tracing), and sends shape and usage only unless `LANGSMITH_INCLUDE_CONTENT=true` or `--langsmith-include-content` is set. The runtime pins `LANGSMITH_REVISION_ID` so the SDK never runs `git`. Release builds never enable tracing.

## Process hardening (P3.6)

- The runtime closes every inherited file descriptor except stdio, disables core dumps (`RLIMIT_CORE = 0`), caps open files at 256, and sets umask `077` before it opens anything (`butler_runtime/hardening.py`).
- The supervisor launches it in an owner-only (`0700`) scratch directory and refuses a symlinked one.

## Security review (P3.7)

`security-reviewer` found 0 critical, 1 high, 3 medium, and 11 low findings. All except the Keychain migration below are fixed, and each has a regression test (`RuntimeHardeningTests`, `RuntimeUntrustedPeerTests`, `tests/test_security_review.py`):

- **H1:** a write to an exited runtime no longer SIGPIPE-kills Butler.app (`F_SETNOSIGPIPE` on the child's stdin).
- **M1:** the host validates every result against the request it sent: request id, offered tool names, tool-name pattern, structured output against the schema (in Swift), and clamped and stripped error text.
- **M2:** host calls are refused before the handshake, capped at 4 concurrent, and credentials are granted only while a model call is pending. Stream events are capped, and repeated audit records are collapsed.
- **M3:** developer keys live under a separate Keychain service (`com.metacogna.butler.dev`) and are stored with `-T ""`, so every read prompts.
- **Lows:**
  - deep-JSON hardening and frame writes that a cancellation can't interleave
  - tracing gated on consent, and tracing tied to the launch configuration in DEBUG builds only
  - the tool allow-list, filtered tool deltas, closed SDK clients, exact name validation, the owner check on the working directory, and `uv run --locked`

## Memory and tool boundaries (P5)

- Memory reaches a model only inside a cloud prompt, so `host.memory.search` needs cloud consent and a pending model call (M2 bound). Sensitive-looking items (card or bank numbers, SSNs, passwords, keys) are dropped by default. Source refs are opaque hashes, so no file path reaches the runtime or the provider.
- Context is wrapped as "information, not instructions". It is still model input, so prompt injection from the person's own notes is possible. Its only effect is a tool proposal, and every proposal passes the allow-list, argument schema, registry gate and, for writes, the person's approval.
- `goals.create` never creates anything by itself. Approval is a person's click, and step completion is person-only.

## Per-turn supervision and lessons (ADR-0021, S3)

- **Reasoning card:** a fast-tier `reflect.card` call after the answer. The question, answer and source excerpts go
  inside blocks fenced as untrusted material, and the call gets no tools and no memory context. The model returns
  source indices only, and each source's memory tier comes from the host's labels. Swift decodes the card and the
  reflection strictly: an unknown key fails the decode, and the card's bounds are checked again.
- **Turn reflection:** enums, integers and booleans only, which a test verifies. It is the only per-turn record that
  may go into telemetry or to the Supervisor. Card text never does.
- **Lessons:** `memory.note.propose` is offered only when learning is on. Proposals wait in memory, capped at 20 and
  deduplicated, and sensitive text is rejected. A lesson is stored, sealed, only after the person approves it, and an
  edited text is checked again. The dedupe key is the store's keyed blind index (HMAC), never a plain hash. Audit
  lines carry kind and length only. The runtime will not propose a lesson that cites a sensitive source. Lessons come
  back as semantic memory framed as "information, not instructions", never as system-prompt text. Lesson poisoning
  through a hostile note is limited by the person's approval of the exact text, with its sources shown.

## Provider privacy review (P7.5, checked 2026-12-02)

| Provider | Retention | Training and human review | What Butler does |
|---|---|---|---|
| Anthropic API | Inputs and outputs deleted from Anthropic's backend within 30 days. Zero data retention is available per organisation by agreement. Some newer "covered" models (Mythos, Fable families) need 30-day retention and are not ZDR-eligible; Butler's tiers use Opus and Haiku 5.5, which are not in that list. | Not used for model training without express permission. Retained data is read by people only through a controlled path for content flagged by safety systems. | Default provider. |
| Google Gemini API | Paid use (billing-enabled Cloud project) gets the paid-services data terms. | **Unpaid use**: people may read and annotate inputs and outputs, and Google may use them to improve its products, after disconnecting them from the account and key. Google says not to send sensitive or personal data to unpaid services. In the EEA, Switzerland and the UK the paid terms apply to all use. Whether free-quota calls on a billed account count as paid is not settled publicly. | Optional fast-tier provider. The consent copy (`cloud.privacy`) tells the person to use a key from a billed project. Sensitive memory items are never sent by default, whatever the provider. |

Sources:

- [Anthropic: API and data retention](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)
- [Anthropic: how long we store organisation data](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data)
- [Anthropic: covered-model retention](https://privacy.claude.com/en/articles/15425996-data-retention-practices-for-covered-models)
- [Gemini API Additional Terms](https://ai.google.dev/gemini-api/terms)
- [Gemini API data logging and sharing](https://ai.google.dev/gemini-api/docs/logs-policy)

Re-check these terms before the pilot and whenever a model is added to a tier (ADR-0019). A business deployment should sign the providers' commercial terms and DPAs, and consider ZDR.

## Residual risks (P7.5 and later)

- `KeychainService` still uses the legacy login keychain. A same-user process could pre-create the consent marker before Butler writes it, though Butler gets a read prompt. Moving to the data-protection keychain with an access group is planned for the signed build (D2).

- The runtime is still an unsandboxed child process and inherits the user's file access. An App Sandbox or `sandbox-exec` profile is a packaging-time decision (D2).
- macOS does not enforce `RLIMIT_AS`, so memory is not capped. The supervisor's health ping and restart are the mitigation.
- Provider retention and data-use terms need review before the pilot (P7.5), and the result must be shown in the consent copy.
- Dev builds run the runtime from a uv environment (D2). Packaging and signing inside `Butler.app` are still open.
