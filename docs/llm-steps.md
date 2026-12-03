---
title: "LLM integration — implementation steps"
source: docs/llm-implementation.md
status: in-progress (P0–P7 implemented; P0.1 acceptance, P1.4 live call and P6.3 packaging open)
updated: 2026-12-02
---

# LLM integration — implementation steps

This file breaks `docs/llm-implementation.md` (the **product** intelligence runtime, not dev-time engineering intelligence) into parent tasks and child tasks. It also reconciles the proposal with what is already in the repo, so the runtime plugs into existing seams instead of creating parallel ones.

**How to read it**

- **Parent tasks** (`P1`, `P2`, …) are phases. Each has an owner subagent, a dependency, and an exit criterion. Don't start a phase until the one it depends on has met its exit criterion.
- **Child tasks** (`P1.3`) are reviewable units of work, sized at roughly one PR or less. Each lists the files it touches and a **Done when** check. Write the test first (TDD).
- `⚠` marks a place where the source doc conflicts with the repo. Section 0 resolves each one.

---

## 0. Reconciliation with the current repo (read first)

These decisions change the source doc's proposed layout. Each is recorded as an ADR in P0.

| # | Source doc says | Repo reality | Resolution |
|---|---|---|---|
| R1 | Python package `core/intelligence/src/butler_intelligence/` | ⚠ `butler_intelligence` already exists: the **engineering-intelligence** package (`engineering-intelligence/src/butler_intelligence`, CLI `butler-intel`). Rules forbid shared code paths or storage. | Name the product package **`butler_runtime`** at `core/intelligence/src/butler_runtime/`. Add a test that fails if either package imports the other. |
| R2 | Contracts live in `shared/contracts/{intelligence,conversation,tools,workflow}/` | ⚠ `shared/schemas/` is canonical, and `shared/schemas/bridge/` already sets the subfolder pattern. | Use **`shared/schemas/runtime/*.schema.json`**. Mirror the schemas in Swift `Codable` and Pydantic v2 (and Zod only if Chrome ever needs them). Validate with `butler-contracts`/`check_contracts.py`. |
| R3 | New capability registry YAML (`memory.search`, `goals.create`, …) | `ButlerCore/Registry/ToolRegistry.swift` already has 19 tools, `RiskLevel` (`read`/`low_risk_write`/`high_risk_write`), and a 6-step gate. `SafeValidator`/`ActionRunner` already run effects. | **No second registry in Python.** Extend the Swift `ToolRegistry` with the new tools. Python only *proposes* tool calls, and Swift validates and executes them. The doc's approval levels map to the existing `approvalPolicy` (see P4.1). |
| R4 | `CredentialBroker` holds the provider keys | `ButlerMacHost/Security/KeychainService.swift` already stores the Gemini and Notion secrets. | `CredentialBroker` wraps `KeychainService`. It never passes keys through argv or env. The runtime gets them over the RPC channel (P3.4). |
| R5 | Start with an OpenAI or Anthropic adapter | `LLMClientPort` + `GeminiLLMClient` + `MockLLMClient` (Swift, `Connectors.swift`) already serve M2 extraction and drafting. `AssistModelPort` is **local-only** (Foundation Models) by design. | Keep `AssistModelPort` local-only and untouched. Add a Swift `RuntimeLLMClient: LLMClientPort` that routes through the sidecar, and keep `GeminiLLMClient` behind a flag until parity (P5.5). The first cloud provider is a user decision (D1). |
| R6 | Memory service inside the Python runtime | `EncryptedStore` (GRDB + AES-GCM) is owned by Swift. | The runtime **never opens the database**. Retrieval goes through a host RPC (`host.memory.search`, read-only) so encryption and consent have a single authority. |
| R7 | Frame protocol: "JSON-RPC-style over stdio" | `butler-bridge-host` already uses 4-byte little-endian length-prefixed JSON frames. | Use the same length-prefixed framing, carrying a JSON-RPC 2.0-shaped envelope. Stdout carries only frames, and diagnostics go to stderr. |
| R8 | Cloud inference is in scope | ⚠ `CLAUDE.md` and `.claude/rules/architecture.md` list cloud inference as **Gen 3: no interfaces until asked**. | This request counts as the "ask", but the guardrail text must be updated in the same change as the P0 ADR. Otherwise every agent will keep refusing the work. |
| R9 | `docs/intelligence-runtime/*.md` | Docs live in `docs/`, and ADRs come from the `butler-adr-lifecycle` skill. | Keep `docs/intelligence-runtime/`, and generate the ADRs through the skill. |
| R10 | Python tooling unspecified | Repo Python uses **uv** (`engineering-intelligence`, `mlOps`). Bun applies to JS only. | `core/intelligence` uses uv with `pytest --cov` and `fail_under = 80`. |

### Decisions (resolved 2026-12-02)

- **D1 → Anthropic Messages API**, via the official `anthropic` Python SDK. Profiles default to `claude-opus-5-5` with explicit `effort: medium`, and server-side refusal fallback is on (`fallbacks: "default"`).
- **D2 → uv environment for dev builds.** The packaging choice for the signed app stays open until the pilot build (P6.3).
- **D3 → Ephemeral by default, with a Save option.** Only Butler-side metadata persists unless the user saves the conversation (P4.4).

### Open decisions (original framing, kept for history)

- **D1 — First cloud provider** (blocks P1.4): Anthropic Messages API, OpenAI Responses API, or keep Gemini (already wired). The doc says to activate one and prove it before building a second.
- **D2 — Python packaging inside the signed app** (blocks P6.3): python-build-standalone embedded in `Contents/Resources`, a PyInstaller/Nuitka single binary in `Contents/Helpers`, or a user-installed uv env for dev builds only.
- **D3 — Conversation persistence default** (blocks P2.4): the doc requires "explicit user-controlled persistence". Choose between ephemeral by default with a Save option, and persisted by default with a Forget option.

---

## P0 — Runtime architecture and contracts

**Owner:** `architect` → `bridge-engineer` · **Depends on:** — · **Exit:** the Swift/Python boundary is agreed in ADRs, schemas validate, and the guardrail docs are updated.

- [ ] **P0.1 Write ADRs** (via `butler-adr-lifecycle`)
  - [x] P0.1.1 ADR: Product intelligence runtime is a Python sidecar supervised by Swift, and Swift stays the OS/permission authority (source doc §2–3).
  - [x] P0.1.2 ADR: Provider abstraction. Butler owns the canonical conversation state, and provider-side state is never relied on (§4.2).
  - [x] P0.1.3 ADR: Package naming and isolation from `engineering-intelligence` (R1) and contract location (R2).
  - [x] P0.1.4 ADR: Single tool authority stays in the Swift `ToolRegistry` (R3).
  - **Done when:** the ADRs are accepted by a human and linked from `docs/intelligence-runtime/architecture.md`. *(ADR-0014 to ADR-0017 are drafted as Proposed and linked. Human acceptance is pending.)*
- [x] **P0.2 Update the scope guardrails** (R8)
  - [x] P0.2.1 Amend `CLAUDE.md` "Product generations" and `.claude/rules/architecture.md` to allow the runtime and cloud inference behind consent, citing the ADR.
  - [x] P0.2.2 Add `.agents/rules/intelligence.md` (owner surface, invariants, forbidden actions), plus `core/intelligence/AGENTS.md`.
  - **Done when:** the rules no longer contradict the plan.
- [x] **P0.3 Define the runtime protocol schemas** in `shared/schemas/runtime/`
  - [x] P0.3.1 `RuntimeEnvelope.schema.json`: `protocolVersion`, `id`, `method` | `result` | `error` | `event`, `inReplyTo`, `sessionId`, `deadlineMs`.
  - [x] P0.3.2 Error taxonomy `RuntimeError.schema.json`: `invalid_request`, `unsupported_version`, `provider_auth`, `provider_rate_limited`, `provider_unavailable`, `timeout`, `cancelled`, `schema_violation`, `policy_denied`, `internal`.
  - [x] P0.3.3 `ModelRequest` / `ModelResponse` / `ModelCapabilities` / `ModelEvent` (discriminated union: `text_delta`, `tool_call_delta`, `structured_delta`, `usage`, `done`, `error`) (§4.1).
  - [x] P0.3.4 Host-side methods the runtime may call: `host.credentials.get`, `host.memory.search`, `host.tool.propose`. Runtime-side methods the host may call: `runtime.hello`, `runtime.generate`, `runtime.stream`, `runtime.cancel`, `runtime.shutdown`.
  - [x] P0.3.5 Valid and invalid fixtures under `shared/schemas/fixtures/runtime/`, and register them in `validate_fixtures.py`.
  - **Done when:** `python3 shared/schemas/validate_fixtures.py` and `check_contracts.py` pass.
- [x] **P0.4 Write the docs skeleton** `docs/intelligence-runtime/{architecture,provider-interface,runtime-protocol,security,evaluation}.md`, filled from §2–9 of the source doc and the decisions above.

## P1 — Provider interface and first adapter

**Owner:** `learning-engineer` (Python) · **Depends on:** P0.3 · **Exit:** a real model call succeeds from a CLI harness, with typed errors, retries, and structured output.

- [x] **P1.1 Scaffold the package** `core/intelligence/` (uv, `pyproject.toml`, `src/butler_runtime/`, `tests/`, ruff, `pytest --cov` with `fail_under = 80`).
  - [x] P1.1.1 Isolation test: `butler_runtime` must not import `butler_intelligence`, and the reverse must also fail (R1).
  - [x] P1.1.2 Add the package to `butler-verify-gate` (`run_gate.py`).
- [x] **P1.2 Domain models** `api/messages.py`, `api/events.py`: Pydantic v2 mirrors of the P0.3 schemas, with a round-trip test against the shared fixtures.
- [x] **P1.3 Provider protocol** `providers/base.py`: `ModelProvider` with `generate`, `stream`, and `get_capabilities`, plus a capability registry. Don't flatten provider differences (§4.1).
  - [x] P1.3.1 `providers/fake.py`: a deterministic scripted provider for all downstream tests.
- [ ] **P1.4 First adapter** (blocked on **D1**) `providers/<provider>.py`
  - [x] P1.4.1 Map `ModelRequest` to the provider request: messages, instructions, response schema, tools.
  - [x] P1.4.2 Map provider stream events to `ModelEvent`.
  - [x] P1.4.3 Error mapping to the P0.3.2 taxonomy. Retry with jittered backoff only for `rate_limited`/`unavailable`, with bounded attempts.
  - [x] P1.4.4 Structured output: validate against `response_schema`, and on failure return `schema_violation` (never pass unvalidated JSON through).
  - [x] P1.4.5 Usage and cost extraction into `ModelResponse.usage`.
  - **Done when:** unit tests use recorded/fake HTTP (no live network in CI), and a manual `uv run python -m butler_runtime.dev_call` succeeds with a dev key. *(Mocked-HTTP tests pass. The manual call with a real key has not been run yet.)*
- [x] **P1.5 Model profiles** `runtime/model_router.py`: named profiles (`chat.default`, `extract.structured`) resolved to provider and model in config, not hardcoded at call sites.

## P2 — Native integration: sidecar, stdio protocol, streaming

**Owner:** `macos-engineer` + `bridge-engineer` · **Depends on:** P1.3 (fake provider is enough) · **Exit:** Swift starts the runtime, streams a fake response, cancels it, and recovers from a crash.

- [x] **P2.1 Python stdio server** `api/protocol.py`: length-prefixed frame reader and writer (R7), dispatch, per-request deadlines, cancellation by `id`, and stdout reserved for frames (lint/test that `print` is never used).
- [x] **P2.2 Swift module** `core/macos/Sources/ButlerIntelligenceHost/` (new SwiftPM target, ButlerCore-free of AppKit)
  - [x] P2.2.1 `RuntimeConnection.swift`: framing that reuses the bridge-host frame code (extract a shared helper rather than copying it), request correlation, and `AsyncThrowingStream` for events.
  - [x] P2.2.2 `RuntimeSupervisor.swift`: spawn with a scrubbed environment, `runtime.hello` version handshake, health ping, restart with backoff and a crash-loop breaker, and graceful `runtime.shutdown` on quit.
  - [x] P2.2.3 Generation counter: context change → generation bump → stale streams are cancelled and may not render (repo invariant).
- [x] **P2.3 Tests**
  - [x] P2.3.1 Swift Testing: framing round-trip, oversize-frame rejection, timeout, cancel mid-stream, child crash → restart → in-flight requests fail with a typed error.
  - [x] P2.3.2 Python: protocol fuzz with malformed frames (fail closed, never crash the loop).
  - [x] P2.3.3 `bridge_doctor.py --frame-selftest` (or a sibling `runtime_doctor.py`) covers the runtime channel.

## P3 — Credentials, permissions, and privacy boundary

**Owner:** `macos-engineer` · **Review:** `security-reviewer` · **Depends on:** P2 · **Exit:** the runtime can call a provider using a Keychain key, and no secret ever reaches argv, env, disk, or logs.

- [x] **P3.1 Provider key UI**: Settings field to add or remove the provider key (Keychain, `kSecAttrSynchronizable = false`). Generalise `KeychainService` from `saveGeminiSecret` to `saveProviderSecret(provider:)`.
- [x] **P3.2 Cloud-inference consent**: a separate, off-by-default toggle stating what leaves the Mac. Revoking it cancels in-flight calls and blocks new ones. Track it with a consent generation, like learning consent.
- [x] **P3.3 `CredentialBroker.swift`**: answers `host.credentials.get` only for the active provider, only while consent is on, and audit-logs the access (shape only).
- [x] **P3.4 Runtime side**: credentials are held in memory per call and never cached to disk. Add a test asserting the secret never appears in stderr or trace output.
- [x] **P3.5 `PermissionBroker.swift`**: answers which capabilities this session may propose, derived from `ToolRegistry` + consent (feeds P5). *(Revised in P5: the allow-list is now exactly the tools with a model-proposal executor, `memory.search` and `goals.create`. Offering tools that could only be denied misled the model.)*
- [x] **P3.6 Sandbox the sidecar**: restricted working directory, no inherited fds except stdio, resource limits (memory/CPU time). Document the residual risk in `security.md`.
- [x] **P3.7** Run the `butler-security-audit` skill, then `security-reviewer`. Fix CRITICAL/HIGH findings before P4. *(0 critical, 1 high, 3 medium, 11 low; all fixed with regression tests except the data-protection Keychain migration, which is deferred to D2. See security.md.)*

## P4 — Conversation service and first UI

**Owner:** `learning-engineer` (Python) + `macos-engineer` (UI) · **Review:** `ux-reviewer` · **Depends on:** P3 · **Exit:** a working, streaming, cancellable conversation in Butler for Mac.

- [x] **P4.1 Conversation model** `runtime/conversation.py`: Butler-owned turn history, a token budget with truncation, and session ids. The runtime is stateless between process restarts, and Swift replays the history on resume.
- [x] **P4.2 Prompt versioning** `prompts/`: versioned prompt files, with `prompt_version` stamped on every request (needed for the M5 learning loop).
- [x] **P4.3 `runtime/intelligence.py`**: orchestrates conversation → model router → provider, emitting events.
- [x] **P4.4 Persistence** (blocked on **D3**): Swift stores conversation **metadata** in `EncryptedStore` (new tables, plus a `StorePort` extension). Content is stored only per the D3 decision. Forget deletes everything.
- [x] **P4.5 Conversation UI** in the Butler panel: streaming text, a Stop button (→ `runtime.cancel`), a retry on typed errors with plain-language copy from `shared/copy`, VoiceOver announcements for stream completion, and no focus stealing.
- [x] **P4.6 Token and cost tracking**: per-session usage shown on request, and a configurable soft budget that warns before it is exceeded.
- **Done when:** e2e with the fake provider covers send → stream → stop → retry, and one manual run with the real provider succeeds. *(The fake-provider e2e runs from Swift against the real runtime process. The manual run with a real provider is waiting on keys in the Keychain.)*
- [x] **P4.7 Complexity-based model routing** (ADR-0019, added on request): fast (Haiku 5.5 or Gemini Flash), standard and deep (Opus 5.5), chosen per task, with a caller override and a Gemini adapter.

## P5 — Context, memory, structured outputs, and tools

**Owner:** `learning-engineer` + `macos-engineer` · **Depends on:** P4 · **Exit:** context-aware answers with source references, and model-proposed actions that execute only through the Swift gate. *(Met. See `docs/intelligence-runtime/architecture.md` → Memory, tools and goals.)*

- [x] **P5.1 Context assembler** `runtime/context_builder.py`: deterministic, minimal context package (no full memory, no browser history) with source references and sensitivity metadata. Reuse `SensitivityClassifier`/`ContextHierarchy` semantics from ButlerCore. Drop `sensitive` items unless the user includes them.
- [x] **P5.2 `host.memory.search`** (Swift): read-only, consent-scoped retrieval over `EncryptedStore` that returns ids, snippets, and source refs (R6).
- [x] **P5.3 Source references in the UI**: each answer lists the context items it used, and clicking one reveals the source.
- [x] **P5.4 Structured intent interpretation**: a structured call that returns a validated intent object. On `schema_violation`, fall back to plain chat and never guess.
- [x] **P5.5 Route `LLMClientPort` through the runtime**: `RuntimeLLMClient` implements `extractStructuredFacts` / `summarize` / `draftProjectUpdate` / `critiqueDraft`. Add a parity test against `MockLLMClient` fixtures. Keep `GeminiLLMClient` behind a flag until parity, then remove it (R5).
- [x] **P5.6 Tool proposals** `orchestration/tool_coordinator.py`
  - [x] P5.6.1 Expose the allowed tools (from P3.5) to the model as provider tool definitions.
  - [x] P5.6.2 Model tool call → `host.tool.propose` → Swift runs `ToolRegistry` gate → `SafeValidator` → approval UI if required → `ActionRunner` → result returned to the runtime (§5.1 steps 1–7).
  - [x] P5.6.3 Add the new tools to `ToolRegistry` with metadata (`memory.search`: `read`; `goals.create`: `low_risk_write` + confirm). `memory.promote` stays **human-only and never model-proposable**. Don't add `email.send`/`browser.navigate` (Gen 3, R8).
  - [x] P5.6.4 Tests: the model can't grant itself a capability, an unapproved write never executes, idempotency keys are deduplicated, and a stale generation drops the result.

## P6 — Goal orchestration (first Guided Goal)

**Owner:** `architect` → `learning-engineer` · **Depends on:** P5 · **Exit:** one end-to-end Guided Goal: proposed by the LLM, approved by the user, executed by the deterministic planner.

- [x] **P6.1 Goal blueprint schema** `shared/schemas/runtime/SuggestedGoalBlueprint.schema.json` that compiles to existing `PlanStep`/`Workflow` (reuse, don't fork).
- [x] **P6.2 Goal planner** `goals/`: LLM proposes a blueprint → schema validation → shown to the user → on approval, Swift `WorkflowPlanner` (existing DAG) owns task state. The LLM never marks steps approved or complete (§5).
- [ ] **P6.3 Packaging** (still blocked on **D2**; dev builds run the runtime through uv. Release builds report "not available in this build"): embed and sign the runtime in `Butler.app` (hardened runtime, notarization-compatible), and add it to `make -C core/macos app` and the Xcode target.
- [x] **P6.4 LangGraph (optional, gated)** — *decided not to introduce it: no workflow needs branching, checkpoints, or human interrupts beyond the approval queue. The tool loop and `WorkflowPlanner` cover current needs. Revisit if a multi-step guided goal needs resumable state.*: introduce it only for a workflow that needs branching, checkpoints, or human interrupts (§8). It must sit behind an `orchestration/` interface, must not own memory or workflow state, and must be swappable. This is a separate ADR.

## P7 — Evaluation, observability, and hardening

**Owner:** `evaluation-engineer` · **Review:** `security-reviewer` · **Depends on:** P5 (start P7.1 alongside P4) · **Exit:** a reproducible, reliable release that passes the gate. *(Met for dev builds. The real-provider budgets and the VoiceOver check are manual before the pilot. See `evaluation.md` → Release gates.)*

- [x] **P7.1 Trace record** per request: request/session ids, provider and model id, prompt version, context ref ids, tool calls, latency, tokens, cost, outcome, and error class. Shape only, with no raw prompts or content by default (§9). Store it in the `TelemetryEvent` path in `EncryptedStore`.
- [x] **P7.2 Product evals** `core/intelligence/evals/` (separate from `engineering-intelligence/evals/`): intent classification, structured extraction fidelity (source-span coverage), tool-proposal correctness, and refusal to act without approval. Run them against the fake provider in CI and the real provider on demand.
- [x] **P7.3 Regression thresholds**: wire them into `butler-verify-gate`, failing on a drop below threshold or a regression greater than 0.05 (mirrors `butler-intel eval`).
- [x] **P7.4 Resilience tests**: provider outage, rate limit storm, sidecar OOM, slow stream with a deadline, Keychain locked, consent revoked mid-stream.
- [x] **P7.5 Privacy review**: assess provider retention and data-use terms, document the result in `security.md`, and show it in the consent copy.
- [x] **P7.6 Optional dev tracing** (LangSmith or similar) behind a dev-only flag. Butler's own audit records stay the source of truth. *(Done early: ADR-0018, `providers/traced.py`, `observability/`, stub-session tests.)*
- [x] **P7.7 Release checklist**: add runtime rows to the architecture guide's release gates (latency p95 to first token, cancel latency, crash recovery, a11y of the conversation UI).

---

## P8 — Supervisor: governed metacognition for the in-app AI

Source: `docs/supervisor/TASKS.md` and `DOSSIER.md` (each opens with a Butler mapping). Decisions: ADR-0020 to ADR-0023. Rules: `.agents/rules/supervisor.md`. Built in phases S0–S9 as a vertical slice; the specialist auditors (TASKS P4.1–P4.3, P4.5), blinded evaluators, real-provider replay, dashboard, SLOs and pilot are later waves.

- [x] **S0 Constitution and ADRs:** `CHARTER.md`, `AUTHORITY.md`, `THREAT-MODEL.md`, `DATA-CLASSIFICATION.md`, `OWNERSHIP.md`, `policy.json` (+ `SupervisorPolicy.schema.json`), ADR-0020 to ADR-0023. *Exit gate: human review of the charter and authority matrix before any code.*
- [x] **S1 Contracts:** `shared/schemas/supervisor/` (events, evidence, reflection, finding, proposal, experiment, approval, deployment, audit, memory record, behaviour bundle, protocol) and runtime additions (`supervision`, `card`, `reflection`, `bundleVersion`, `memoryTier`), with fixtures, Pydantic export, parity tests and Swift mirrors.
- [x] **S2 Sovereign store:** `butler_supervisor` package; SQLite + FTS5, SQLAlchemy 2, Alembic; sealed evidence; append-only hash-chained audit; provenance; backup, restore, doctor. *(Also an OCEL 2.0 object-centric process log projected from every event in the same transaction, with flat-log and directly-follows views and a spec-named export: `docs/supervisor/PROCESS-LOG.md`. The S1 event contract gained `objects` (hashed session, turn, conversation, lesson and goal ids) and millisecond timestamps for this.)*
- [x] **S3 Product memory tiers, per-turn supervision, card and lessons:** retrieval plan, tier quota, `reflect.card`, `ReasoningCardView`, `LessonCenter`, migration v7.
- [x] **S4 Observation and ingestion:** event taxonomy v1, Swift outbox, `SupervisorProcess`, idempotent ingestion with allow-list redaction, health report. *(Built as `butler-supervisor-serve` (stdio hello / ingest / status / shutdown, policy-hash pin, per-event dead-lettering), outbox migration v11 written in the trace's transaction, `SupervisorEventFactory` with installation-keyed references, `SupervisorClient` and `SupervisorController` (off by default, needs cloud consent, Keychain store key and Ed25519 approval key), producers for model calls, reflections, corrections, lessons, goals, memory searches and tool proposals, and a Settings card. How it works: `docs/supervisor/SUPERVISOR.md`.)*
- [x] **S5 Reflection and supervisor memory:** evidence bundles, `supervise.reflect`, epistemic rules, finding lifecycle, memory writer and retrieval, triggers and budget, `supervisor_reflection` eval. *(Built: deterministic detectors and evidence bundles, one grounded `supervise.reflect` call through `host.model.generate` (bidirectional stdio; runtime profile + `supervise-v1` prompt; no product-memory context), finding lifecycle with signature dedupe, episodic memory per reflection, triggers (session end, 30 min idle, `reflect_due`) and policy budgets, `butler-supervisor-eval`. Hypothesis memory and the memory loops are the separate `butler_supervisor.maintenance` work. How it works: `docs/supervisor/SUPERVISOR.md` §5.)*
- [x] **S6 Proposals and experiments:** proposal state machine, behaviour bundles and `--bundle`, baseline-versus-candidate replay, protected evals manifest. *(Built: runtime `--bundle` with byte-identical canonical bundles and a version stamp on every response; deterministic drafting rules from substantiated findings; legal-transition state machine that stops the Supervisor at awaiting_approval; in-process replay experiments over `replay_v1.jsonl` with tolerances and declared trade-offs; protected-dataset manifest in the gate; `proposals.list`, `proposal.show`, `experiment.run`. How it works: `docs/supervisor/SUPERVISOR.md` §6.)*
- [x] **S7 Governance:** review sheet, LocalAuthentication, Ed25519 approvals, promotion, guardrail monitoring, pre-authorised rollback. *(Built: Swift `SupervisorGovernor` (LocalAuthentication, Ed25519 signing with whole-second timestamps, bundle files re-hashed and written 0600, runtime restart with `--bundle`, restore on failure, rollback on request or by hand), review card and sheet, autonomy picker; Python `governance.py` (approval and deployment verification, state moves), `monitor.py` (policy guardrails before/after the promotion; accept or request rollback), new `supervisor.bundle.get` and `supervisor.memory.apply`. Cross-language signature test. How it works: `docs/supervisor/SUPERVISOR.md` §7.)*
- [x] **S8 Repo review and CLI:** `butler-supervisor` CLI; `audit architecture` from an opt-in pre-push hook and a read-only CI job. *(Built: `butler-supervisor review` (`repo_review.py`: prompts edited in place, schemas without fixtures, ADR drift, prompt families without evals, contract and protected-dataset drift, eval regressions; findings are proposals), opt-in pre-push on main (`git config butler.supervisorReview true`, never blocks), read-only CI job `metacognition-review` with an artifact; CLI views `events`, `findings`, `proposals`, `proposal` and developer actions `reflect`, `experiment` (refused on Butler.app's store); no approve/promote on the CLI. How it works: `docs/supervisor/SUPERVISOR.md` §8.)*
- [x] **S9 Slice acceptance:** end-to-end observe → reflect → find → propose → experiment → approve → promote → monitor → roll back → audit → restore; reviews by `security-reviewer`, `ux-reviewer`, `architect`. *(Built: `tests/test_acceptance.py` runs the loop through the real serve process with the real runtime and fake provider; the reviews' critical and high findings were fixed: Swift's own candidate and baseline check (`SupervisorCandidateCheck`, runtime hello `bundleVersion`), rollback to what Swift ran, one host call at a time, retried rollback requests, and a review sheet that stays open with plain errors. Known gaps: `docs/supervisor/SUPERVISOR.md` §9.)*

## Later (explicitly out of scope until the pilot asks for it)

- Second cloud adapter and local adapter (Ollama). The `ModelProvider` interface already allows both.
- Commercial backend model gateway: auth, metering, rate limits, routing, abuse prevention (§9).
- Multi-agent planning, high-risk tools (`email.send`, `browser.navigate`), and Chrome-originated LLM requests (which would always go Chrome → bridge → Swift → runtime, never directly).

## First two weeks mapped to tasks (source doc §10)

| Days | Source doc | Tasks |
|---|---|---|
| 1–2 | Architecture and contracts | P0.1–P0.4 (+ resolve D1) |
| 3–4 | Provider integration | P1.1–P1.5 |
| 5–6 | Native integration | P2.1–P2.3, P3.1–P3.4 |
| 7–8 | Conversation service | P4.1–P4.5 |
| 9–10 | Quality and context | P5.1–P5.3, P7.1, integration tests |

P3.5–P3.7 (permission broker, sandbox, and security review) are not in the source doc's sprint, but they must land before any tool use (P5.6).

## Verification commands per surface

```sh
# Python runtime
cd core/intelligence && uv run --group dev pytest --cov
# Contracts
python3 shared/schemas/validate_fixtures.py
# macOS
python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests
# Everything
python3 .agents/skills/butler-verify-gate/scripts/run_gate.py
python3 .agents/skills/butler-security-audit/scripts/security_audit.py
```
