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
| [ADR-0001](../adr/0001-product-intelligence-runtime-is-a-python-sidecar-supervised-.md) | A Python sidecar supervised by Butler for Mac over stdio. Swift stays the authority. |
| [ADR-0002](../adr/0002-butler-owns-canonical-conversation-state-behind-a-provider-n.md) | Butler owns conversation state behind a provider-neutral interface. Anthropic is the first adapter, and conversations are ephemeral by default. |
| [ADR-0003](../adr/0003-product-runtime-package-is-butler-runtime-isolated-from-engi.md) | The package is `butler_runtime` and is isolated from `butler_intelligence`. Contracts live in `shared/schemas/runtime/`. |
| [ADR-0004](../adr/0004-swift-toolregistry-stays-the-single-tool-authority-the-runti.md) | The Swift `ToolRegistry` is the single tool authority, and the runtime only proposes. |
| [ADR-0005](../adr/0005-developer-only-langsmith-tracing-of-runtime-model-calls-shap.md) | Developer-only LangSmith tracing, shape-only by default. |
| [ADR-0006](../adr/0006-complexity-based-model-routing-across-fast-standard-and-deep.md) | Complexity-based routing: fast (Haiku or Gemini Flash), standard and deep (Opus 5.5). |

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
| Tool coordinator | Python proposes, Swift executes | Sometimes | Proposals only (ADR-0004) |
| Workflow engine | Swift `WorkflowPlanner` | No | Task state. The LLM never marks steps approved or complete. |

## In the app (P4)

- `IntelligenceRuntimeController` starts the runtime only while cloud consent is on and at least one provider key (Anthropic or Gemini) is saved. It passes the providers with keys at launch, restarts when keys or the fast-model choice change, and on revocation cancels in-flight work before stopping.
- **Ask tab** (panel): `ConversationViewModel` over `ConversationTranscript`, the Butler-owned history. It streams answers, supports Stop (which cancels the runtime request) and Try again, and offers "Use a larger model" (deep tier). Conversations are ephemeral unless saved (D3): metadata is always sealed in `EncryptedStore`, but the title and turn text are stored only after Save, and Forget deletes both. Token use is shown, with a soft budget warning.
- **Existing LLM features:** extraction, summary, draft and critique use `RuntimeLLMClient` (an `LLMClientPort`) whenever the runtime is ready. Each task names its profile, so summaries take the fast tier and the rest the standard tier. Swift validates every result again (`RuntimeResponseValidator`).

## Invariants

1. **Recommender proposes; action runner disposes.** No effect happens in Python.
2. **The runtime never opens the database** and never holds a provider key beyond one call. The dev-only tracing key is held for the life of the process.
3. **Stdout carries frames only.** Diagnostics go to stderr and carry shape only.
4. **Generations invalidate stale work.** A context or consent change bumps the generation. Stale streams are cancelled and can't render.
5. **Fail closed** on malformed frames, schema violations, unknown methods, and version mismatches.

See [runtime-protocol.md](runtime-protocol.md), [provider-interface.md](provider-interface.md), [security.md](security.md), and [evaluation.md](evaluation.md).
