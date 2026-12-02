---
title: "Product intelligence runtime — architecture"
status: proposed
updated: 2026-12-02
---

# Product intelligence runtime: architecture

The product intelligence runtime is the LLM layer Butler uses with its users: conversation, structured interpretation, tool proposals, and later goal planning. It is **not** the dev-time engineering intelligence (`engineering-intelligence/`). See `docs/llm-implementation.md` for the original proposal and `docs/llm-steps.md` for the task plan.

## Decisions

| ADR | Decision |
|---|---|
| [ADR-0014](../engineering-intelligence/adr/0014-product-intelligence-runtime-is-a-python-sidecar-supervised-.md) | A Python sidecar supervised by Butler for Mac over stdio. Swift stays the authority. |
| [ADR-0015](../engineering-intelligence/adr/0015-butler-owns-canonical-conversation-state-behind-a-provider-n.md) | Butler owns conversation state behind a provider-neutral interface. Anthropic is the first adapter, and conversations are ephemeral by default. |
| [ADR-0016](../engineering-intelligence/adr/0016-product-runtime-package-is-butler-runtime-isolated-from-engi.md) | The package is `butler_runtime` and is isolated from `butler_intelligence`. Contracts live in `shared/schemas/runtime/`. |
| [ADR-0017](../engineering-intelligence/adr/0017-swift-toolregistry-stays-the-single-tool-authority-the-runti.md) | The Swift `ToolRegistry` is the single tool authority, and the runtime only proposes. |
| [ADR-0018](../engineering-intelligence/adr/0018-developer-only-langsmith-tracing-of-runtime-model-calls-shap.md) | Developer-only LangSmith tracing, shape-only by default. |
| [ADR-0019](../engineering-intelligence/adr/0019-complexity-based-model-routing-across-fast-standard-and-deep.md) | Complexity-based routing: fast (Haiku or Gemini Flash), standard and deep (Opus 5.5). |

## Shape

```
Butler for Mac (Swift, authority)                 butler_runtime (Python sidecar)
┌──────────────────────────────────────┐          ┌──────────────────────────────────┐
│ Panel UI ── RuntimeLLMClient         │          │ api/protocol.py  (frame loop)    │
│              │                        │  stdio   │ api/dispatcher.py (methods)      │
│ ButlerIntelligenceHost               │◀────────▶│ runtime/model_router.py          │
│   RuntimeSupervisor (spawn, hello,   │  frames  │ providers/{fake,anthropic}.py ───┼──▶ HTTPS
│     ping, restart, shutdown)         │          │                                  │   (consent only)
│   RuntimeConnection (correlate,      │          │ host.* calls back to Swift for   │
│     stream, cancel, generations)     │          │ credentials, memory, and tools   │
│ CredentialBroker · PermissionBroker  │          └──────────────────────────────────┘
│ ToolRegistry → SafeValidator → ActionRunner · EncryptedStore · Keychain        │
└──────────────────────────────────────┘
```

## Responsibilities

| Component | Lives in | Uses an LLM? | Owns |
|---|---|---|---|
| Supervisor and connection | Swift `ButlerIntelligenceHost` | No | Process lifecycle, handshake, correlation, generations |
| Provider gateway | Python `providers/` | Yes | Mapping `ModelRequest` to the provider API and back, errors, retries |
| Model router | Python `runtime/model_router.py` | No | Mapping a profile (`chat.default`) to a provider and model |
| Conversation service | Python (P4) and Swift (persistence) | Sometimes | Turn history and budget (stateless across restarts) |
| Context assembler | Python (P5), via `host.memory.search` | No | A minimal context package with source refs |
| Tool coordinator | Python proposes, Swift executes | Sometimes | Proposals only (ADR-0017) |
| Workflow engine | Swift `WorkflowPlanner` | No | Task state. The LLM never marks steps approved or complete. |

## In the app (P4)

- `IntelligenceRuntimeController` starts the runtime only while cloud consent is on and at least one provider key (Anthropic or Gemini) is saved. It passes the providers with keys at launch, restarts when keys or the fast-model choice change, and on revocation cancels in-flight work before stopping.
- **Ask tab** (panel): `ConversationViewModel` over `ConversationTranscript`, the Butler-owned history. It streams answers, supports Stop (which cancels the runtime request) and Try again, and offers "Use a larger model" (deep tier). Conversations are ephemeral unless saved (D3): metadata is always sealed in `EncryptedStore`, but the title and turn text are stored only after Save, and Forget deletes both. Token use is shown, with a soft budget warning.
- **Existing LLM features:** extraction, summary, draft and critique use `RuntimeLLMClient` (an `LLMClientPort`) whenever the runtime is ready. Each task names its profile, so summaries take the fast tier and the rest the standard tier. Swift validates every result again (`RuntimeResponseValidator`).

## Memory, tools and goals (P5, P6)

- **Host features.** In `runtime.hello` the host advertises `hostFeatures` (`memory.search`, `tool.propose`). The runtime calls only advertised features (`AdvertisedHost`), so a host that cannot serve memory is never asked.
- **Context (P5.1, P5.2).** For `chat.*` and `reason.*` (or when `metadata.useContext` is set), the runtime asks `host.memory.search` for items relevant to the latest question. `MemorySearchBroker` requires cloud consent. `LocalMemoryIndex` searches saved conversations, project records, approved goals and authorized notes with a deterministic lexical ranking, and returns opaque `sourceRef`s (`note:<hash>`, never paths). Items marked sensitive are dropped unless `includeSensitive` is set. The context is labelled as information, not instructions, and capped at 6 items and 6,000 characters.
- **Sources (P5.3).** The response carries `sources`; the Ask tab lists them under the answer, and a note source opens in its app after re-validation against the authorized folders.
- **Tools (P5.6).**
  - Conversations offer the model only `PermissionBroker.modelProposable` ∩ registry: `memory.search` (read) and `goals.create` (low-risk write).
  - Each call goes `host.tool.propose` → `ToolProposalBroker` → argument schema → the registry's 6-step gate (audited) → executor. Reads run; writes are queued for approval.
  - The runtime loops at most 4 tool rounds and returns `toolRounds`. The model never executes anything.
- **Intent (P5.4).** `IntentInterpreter` uses `classify.intent` (fast tier) with a schema, and any failure falls back to plain chat. A `plan_goal` intent shows "Plan as a guided goal" in the Ask tab.
- **Guided goals (P6).** A `SuggestedGoalBlueprint` (schema-first) comes from `plan.goal` (deep tier) or from a `goals.create` proposal. It compiles through `WorkflowPlanner.validateDAG`, so it must be acyclic and over registered tools. The person approves or declines it in `SuggestedGoalCenter`, and only then is a sealed `SuggestedGoalRecord` stored. Only the person marks steps done, and a step can't be completed before its dependencies.

## Invariants

1. **Recommender proposes; action runner disposes.** No effect happens in Python.
2. **The runtime never opens the database** and never holds a provider key beyond one call. The dev-only tracing key is held for the life of the process.
3. **Stdout carries frames only.** Diagnostics go to stderr and carry shape only.
4. **Generations invalidate stale work.** A context or consent change bumps the generation. Stale streams are cancelled and can't render.
5. **Fail closed** on malformed frames, schema violations, unknown methods, and version mismatches.

See [runtime-protocol.md](runtime-protocol.md), [provider-interface.md](provider-interface.md), [security.md](security.md), and [evaluation.md](evaluation.md).
