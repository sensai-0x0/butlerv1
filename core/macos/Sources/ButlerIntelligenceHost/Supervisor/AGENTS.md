# AGENTS.md — Runtime Supervisor

Instructions for agents working on `RuntimeSupervisor`, the Swift actor that owns the intelligence runtime process. This file takes precedence for this directory. It inherits [core/macos/AGENTS.md](../../../AGENTS.md), [.agents/rules/intelligence.md](../../../../../.agents/rules/intelligence.md) and [ADR-0014](../../../../../docs/engineering-intelligence/adr/0014-product-intelligence-runtime-is-a-python-sidecar-supervised-.md).

## 1. Role: the process layer, not the Supervisor

`RuntimeSupervisor` is **not** Butler's Supervisor. The metacognitive role (watching how well Butler's in-app AI does its work, forming evidence-backed judgements, and proposing improvements a person approves) belongs to the product **Supervisor**, `butler_supervisor`. See [core/intelligence/supervisor/AGENTS.md](../../../../intelligence/supervisor/AGENTS.md) and [docs/supervisor/CHARTER.md](../../../../../docs/supervisor/CHARTER.md).

`RuntimeSupervisor` is the operational layer underneath: it keeps the model runtime process alive, compatible and current, so that work exists to be judged. It monitors and controls the *process*, never the quality or content of what the model produces.

| Job | How it does it |
|---|---|
| **Know what the runtime can do** | The `runtime.hello` handshake records the runtime's version and model capabilities. An incompatible version is a hard stop (`failed(.incompatibleVersion)`), never a restart. |
| **Know whether it is working** | `ping(timeout:)` checks health. A runtime that misses a ping is terminated, and the exit handler restarts it. |
| **Know whether it keeps working** | Crashes are counted within `RestartPolicy.window`. At `maxCrashes` it stops trying (`failed(.crashLoop)`) rather than thrash. |
| **Drop work that is no longer relevant** | `bumpGeneration()` passes a context or consent change to the connection, which cancels stale in-flight work so it can't render (repo invariant). |
| **Stop cleanly** | `shutdown()` asks the runtime to exit, then terminates it after `shutdownTimeout`. A deliberate stop is never mistaken for a crash. |
| **Recover honestly** | On a crash every in-flight call fails with a typed error (`connectionLost`), then the runtime restarts with exponential backoff. Nothing is silently retried on the user's behalf. |
| **Report one honest state** | `RuntimeSupervisorState` (`idle`, `starting`, `ready`, `restarting`, `failed`, `stopped`) answers "can Butler call a model right now?". `activeConnection()` returns a connection only when `ready`. |

It sees process events, versions, capabilities, timings and exit codes. It does not see or judge prompts, answers or context, and it forms no findings or proposals: that is the Supervisor's job.

## 2. What it must not do

- **Never read, log or judge content.** Log shape only: state changes and exit status. No prompts, completions, context snippets, tool arguments or keys (`.agents/rules/intelligence.md` §3).
- **Never grant authority.** The default host handler is `DenyAllHostHandler`. What the runtime may ask the host for comes from the brokers the app injects (`CredentialBroker`, `MemorySearchBroker`, `ToolProposalBroker`). Tool authority stays with `ToolRegistry` → `SafeValidator` → `ActionRunner` (ADR-0017).
- **Never decide consent.** Whether the runtime should run at all is decided by `IntelligenceRuntimeController` in `ButlerMacHost` (cloud-inference consent and saved keys). On revocation the controller bumps the generation before stopping. The supervisor only carries out start and stop.
- **Never judge answer quality.** Result validation is `RuntimeResponseValidator`; call shape goes to the injected `RuntimeCallObserver`; quality is measured by the evaluation suite ([evaluation.md](../../../../../docs/intelligence-runtime/evaluation.md)) and judged by the Supervisor.
- **Never hold secrets.** The runtime starts from `RuntimeLaunchConfiguration` with a scrubbed environment and a private working directory. Keys reach it per call through `host.credentials.get`, never argv, env or disk.
- **Never retry a model call after a crash.** Fail it typed; the caller decides what to do.
- **Never block or sleep for real in tests.** Time is injected (`sleep:`), and so is the process (`launcher:`).

## 3. Where things live

| Concern | File |
|---|---|
| Lifecycle, handshake, health, restart, shutdown | `Supervisor/RuntimeSupervisor.swift` |
| Launch configuration, scrubbed environment, `RestartPolicy` (backoff and crash-loop breaker) | `../RuntimeProcess.swift` |
| Request correlation, streaming, cancellation, generations, `DenyAllHostHandler` | `../RuntimeConnection.swift` |
| When the runtime runs (consent, keys, providers) | `ButlerMacHost/Intelligence/IntelligenceRuntimeController.swift` |
| Tests | `Tests/ButlerIntelligenceHostTests/Supervisor/RuntimeSupervisorTests.swift` |

## 4. Invariants and the tests that pin them

| Invariant | Test |
|---|---|
| Start completes the handshake before `ready` | `startHandshakesAndBecomesReady` |
| A crash fails in-flight calls with a typed error, then restarts | `crashFailsInFlightTypedThenRestarts` |
| Repeated crashes trip the breaker and stop restarts | `crashLoopBreakerStopsRestarting` |
| An incompatible runtime fails without restarting | `incompatibleVersionFailsWithoutRestart` |
| A launch failure is reported, not hidden | `launchFailureIsReported` |
| Shutdown is graceful and never triggers a restart | `shutdownIsGracefulAndDoesNotRestart` |
| A generation bump reaches the connection | `generationBumpPassesThroughToTheConnection` |
| Backoff grows and is capped | `backoffGrowsAndIsCapped` |
| The environment is scrubbed; no secrets in argv; private working directory | `RuntimeLaunchConfigurationTests` |

## 5. Changing the supervisor

- Write the failing test first, using the fake launcher and injected `sleep` from `RuntimeTestSupport.swift`.
- Keep it an `actor`. Guard every async continuation with `launchID` so a stale launch can't change state.
- A new state or failure is a contract change for the app UI: update `IntelligenceRuntimeController` and [architecture.md](../../../../../docs/intelligence-runtime/architecture.md) in the same change. Changing who holds authority over the runtime needs an ADR that supersedes ADR-0014.
- Run, from `core/macos/`:
  - `swift test --filter RuntimeSupervisorTests` and `swift test --filter RuntimeLaunchConfigurationTests`
  - `swift test --filter ButlerIntelligenceHostTests`
- Then, from the repo root: `python3 .agents/hooks/macos-guard.py --scan core/macos`.
