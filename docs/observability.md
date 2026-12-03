---
title: Observability, logging and monitoring across Butler
status: Proposal. Phase O1 is implemented (2026-12-03); O2 to O6 are proposed. Decisions marked ADR need one before they ship.
date: 2026-12-03
---

# Observability: logging and monitoring across Butler

Butler is one product written in four languages and run as five kinds of process on one Mac. This document maps what each part records today, sets out the constraints any design has to respect, and recommends how to log, measure and monitor across the monorepo, including when an external service is worth it.

**The short answer**

1. **Treat it as three signals, not one.** Diagnostic *logs* are for developers. *Telemetry* (metrics and traces) is for Butler and its Supervisor. The *audit* trail is for the user. Each has a different audience, store and retention, and mixing them is how content leaks.
2. **Use one schema and many emitters.** Write one closed, shape-only event catalogue in `shared/` and generate typed loggers for Swift, TypeScript and Python from it, the same way design tokens and UI copy already work. Each language keeps its native logger.
3. **Send all logs to one sink, the user's own Mac.** On macOS that is unified logging (`os.Logger`). Python and the bridge host already write to stderr; the Mac app should forward those lines into unified logging after checking them against the schema. It currently throws them away.
4. **Don't adopt external monitoring by default.** Butler has no servers to watch, and its rules forbid content leaving the Mac without consent. For the pilot, use a user-initiated *Export diagnostics* bundle. Add crash reporting only behind its own off-by-default consent (that needs an ADR). Use OpenTelemetry for development and CI, not in the shipped app.

---

## 1. Constraints any design must respect

These come from the repo's rules and ADRs, not preference.

| Constraint | Source | What it means for observability |
|---|---|---|
| Logs carry shape, not content | `.claude/rules/security.md`, `.agents/rules/intelligence.md` | Never log prompts, completions, note or page text, file paths, URLs, credentials or bridge payloads. Log ids, types, sizes, counts, durations, outcomes and error classes. |
| Bridge frames are never logged | `.agents/rules/bridge.md` | Log `type`, `msgId`, size, latency and outcome only. |
| No network listeners for IPC | `.claude/rules/security.md` | No in-app HTTP, TCP or OTLP collector on `localhost`. Chrome never calls `localhost`. |
| Local-first, consent-gated | ADR-0006, ADR-0014 (cloud consent) | Nothing leaves the Mac without an explicit, revocable consent. Learning is off by default. |
| Swift owns storage | `.claude/rules/architecture.md` | Durable telemetry lives in Butler.app's encrypted store. The Supervisor's `supervisor.sqlite` is the one narrow exception. |
| stdout is protocol | runtime and bridge host | `butler_runtime` and `butler-bridge-host` speak framed protocols on stdout. Diagnostics may use stderr only. |
| Chrome logs are visible | `src/lib/log.ts` | Anyone who opens the service-worker console sees them, so they're shape-only too. |
| Engineering memory is separate | ADR-0011, `.claude/rules/architecture.md` | Dev-time agent telemetry (`engineering-intelligence/`) must never share storage or code paths with product telemetry. |

## 2. What exists today

| Process | Language | Logs | Telemetry and traces | Audit | Gap |
|---|---|---|---|---|---|
| **Butler.app** | Swift | `os.Logger`, subsystem `com.metacogna.butler`, 11 categories (`app`, `assist`, `accessibility`, `bridge`, `store`, `runtime`, `runtime-supervisor`, `routines`, `launcher`, `intelligence-runtime`, `connectors`) | `TelemetryEvent` (category, metric, value ms, count, tags), sealed in the encrypted store. `RuntimeTraceRecorder` writes a shape-only `runtime.call` per model call. | `AuditEvent` (type, actor, summary) in the encrypted store | No shared event names; privacy annotations are used in only 9 places; nothing a user can export. |
| **butler-bridge-host** | Swift CLI | `os.Logger` category `bridge-host` (O1): start, socket failure, Mac not running, rejected frame size, relay totals | None | None | ~~Silent~~ Fixed in O1. |
| **Chrome extension** | TypeScript | `log.warn` and `log.error` to the service-worker console (`src/lib/log.ts`) | Activity sync to the Mac (site and workflow names only) | None | No levels below warn, no structure, no correlation id. |
| **butler_runtime** | Python | Shape-only logger on stderr (`diagnostics.py`), with a test that a secret never reaches stderr | Calls are reported back to Swift as `RuntimeCallTrace`. LangSmith tracing is dev-only (ADR-0018, Proposed). | n/a | ~~Butler.app discarded its stderr~~ Fixed in O1: `RuntimeLogForwarder` validates each line and forwards it to category `runtime`. |
| **butler_supervisor** | Python | `butler_supervisor.diagnostics` (O1), same format and allow-list as the runtime; forwarded to category `supervisor` | Its whole job: an OCEL 2.0 object-centric process log in `supervisor.sqlite` ([PROCESS-LOG.md](supervisor/PROCESS-LOG.md)), fed from Butler's outbox (bounded at 10,000, at least once, deduplicated). | Hash-chained audit | ~~No logger~~ Fixed in O1: `serve_start`, `serve_exit` and `serve_crash`. |
| **engineering-intelligence** | Python | Hooks write to stderr and fail open | Episode journal in PostgreSQL, plus OCEL episodes (Phase 6) | Governance decisions | Dev-time only; must stay separate. |
| **mlOps** | Python | Console | Optional MLflow runs in `./mlruns` | n/a | Fine for its purpose. |

Butler already has the hard part: durable, private, shape-only telemetry and a process-mining log. What's missing is plain *diagnostic logging* that is consistent across languages and that someone can read when something breaks.

## 3. Three signals, kept apart

| | **Logs** | **Telemetry** | **Audit** |
|---|---|---|---|
| Question it answers | What happened, and why did it break? | How well is Butler doing? | What did Butler do on my behalf? |
| Audience | Developers, and support with the user's consent | Butler, the Supervisor, release gates | The user |
| Store | Unified logging on the Mac (rotated by the OS) | Encrypted store, then the Supervisor outbox | Encrypted store |
| Retention | Days, managed by macOS | Bounded and purgeable | Kept until the user deletes it |
| Leaves the Mac | Only in a user-initiated export | Only through cloud or Supervisor consent | Never |

The rule that keeps them apart: **an event is emitted to exactly one signal.** If a model call needs to be debugged *and* measured, the log line and the `runtime.call` trace share a `requestId`, but neither copies the other.

## 4. Logging across languages: one schema, many emitters

### 4.1 The event catalogue

Add `shared/observability/events.json`, a closed catalogue that works like `shared/copy/strings.json`:

```json
{
  "bridge.frame.rejected": { "level": "warning", "fields": { "type": "enum", "reason": "enum", "bytes": "int" } },
  "runtime.call.finished": { "level": "info",    "fields": { "requestId": "id", "outcome": "enum", "latencyMs": "int" } },
  "store.migration.failed": { "level": "error",  "fields": { "fromVersion": "int", "errorClass": "string" } }
}
```

A generator, `shared/observability/build_events.py`, writes:

- **Swift:** `enum ButlerLogEvent` and a `ButlerLog` facade over `os.Logger`
- **TypeScript:** a `LogEvent` union and typed `log.event()` in `src/lib/log.ts`
- **Python:** `Literal` event names and a typed `log_event()` for `butler_runtime` and `butler_supervisor`

The generator also lints. It rejects any field named like content (`text`, `prompt`, `url`, `path`, `body`, `note`, `content`, `query`, `email`), any free-form `string` field without an explicit `"shape": true` review, and any event outside the catalogue. This makes "shape, not content" a build error instead of a code-review hope. `engineering-intelligence` gets its own catalogue, kept separate.

### 4.2 One record shape

Every emitter produces the same closed record, defined in `shared/schemas/observability/LogRecord.schema.json` (`additionalProperties: false`):

| Field | Example | Notes |
|---|---|---|
| `ts` | `2026-12-03T10:42:07.123Z` | UTC |
| `level` | `debug` · `info` · `notice` · `warning` · `error` · `fault` | Maps to `os.Logger` levels |
| `component` | `bridge-host`, `chrome.sw`, `runtime` | Which process and module |
| `event` | `bridge.frame.rejected` | Catalogue name |
| `fields` | `{ "type": "workflow_draft", "reason": "invalid_payload" }` | Typed, per the catalogue |
| `correlation` | `{ "generation": 41, "msgId": "…", "requestId": "…" }` | See 4.3 |
| `errorClass` | `DecodingError.keyNotFound` | Class or code only, never the message text |

### 4.3 Correlation across processes

Butler already has the ids it needs, so don't add a second system:

- **`generation`** ties every async step to the context it belonged to (it already invalidates stale work).
- **`msgId`** follows one bridge frame from Chrome, through the bridge host, to the Mac.
- **`requestId`** follows one model call from Swift into the runtime and back (it's already on `RuntimeCallTrace`).
- **`sessionRef`**: the Supervisor's blind-indexed session reference (`supervisorRef`), never the raw id.

A W3C `traceparent` in the bridge envelope would allow full distributed tracing later, but that changes the bridge contract, so it needs its own ADR and is out of scope here.

### 4.4 Per language

**Swift (Butler.app and the Butler bar).** Keep `os.Logger`; it's free, fast, rotated by the OS and private by default.

```swift
ButlerLog.bridge.event(.frameRejected(type: .workflowDraft, reason: .invalidPayload, bytes: 812),
                       correlation: .init(generation: gen, msgId: frame.msgId))
```

The facade interpolates every catalogue field as `privacy: .public`, because the catalogue has already guaranteed it's shape. Anything else stays `.private` (the default), so it's redacted in logs collected off a user's Mac. Read logs live with:

```sh
log stream --level debug --predicate 'subsystem == "com.metacogna.butler"'
log show --last 1h --predicate 'subsystem == "com.metacogna.butler" AND category == "bridge"'
```

**butler-bridge-host (Swift CLI).** Its stdout is Native Messaging and Chrome doesn't surface its stderr usefully, so give it an `os.Logger` with category `bridge-host`. This is the cheapest fix with the biggest effect: today it's silent.

**Python (runtime and Supervisor).** Keep stdlib `logging` (no new dependency). Swap the formatter in `diagnostics.py` for one that writes one JSON `LogRecord` per line on stderr, and give `butler_supervisor` the same module. Then fix the drop in Swift: `RuntimeProcess` should read stderr line by line, validate each line against `LogRecord`, and forward valid ones to `os.Logger` category `runtime` at the matching level. Invalid lines are counted and dropped, never logged raw. That way a buggy Python change can't smuggle content into the system log. The test that a secret never reaches stderr stays, and gets a Swift twin: a secret never reaches the forwarded log.

**Chrome (TypeScript).** Extend `src/lib/log.ts` with the generated `log.event()` and a level gate (debug and info only in dev builds). Keep the last 200 records in a ring buffer in `chrome.storage.session`, which clears when the browser closes. They are never sent anywhere on their own; they're included only in a user-initiated export (section 6).

**engineering-intelligence.** No change. It's dev-time, it already fails open to stderr, and it must not share code with product logging.

## 5. Metrics and traces

Butler doesn't need a metrics stack; it needs the numbers its release gates already name, computed from telemetry it already stores.

| Measure | Budget | Source |
|---|---|---|
| Save to chip | p95 under 250 ms | New `cue.latency` `TelemetryEvent` |
| Activation to picker | p95 under 150 ms | New `picker.latency` `TelemetryEvent` |
| Runtime first event (fake provider) | under 2 s | `runtime.call` `first_event_ms` |
| Runtime first event (real, fast tier) | p95 under 2.5 s | `runtime.call` `first_event_ms` |
| Offer outcomes | accepted, dismissed or expired rate | New `cue.outcome` `TelemetryEvent` |

Add a **Diagnostics** view in the Studio's Settings that shows these percentiles from the local store, with no network. The Supervisor already reads the same events through its outbox for deeper analysis. Process mining (pm4py on the OCEL export) is the right tool for questions like "which path do dismissed offers take?", and it's already built.

## 6. External monitoring: when it's worth it

Butler is a desktop app with no backend, so classic monitoring (dashboards, uptime checks, alert pagers) has nothing to watch. The real question is how *you* learn that something broke on a pilot user's Mac.

| Option | What you get | Fit for Butler | Verdict |
|---|---|---|---|
| **Local only** (unified logging, encrypted telemetry) | Everything, on the user's Mac | Matches every constraint | **Default, now** |
| **MetricKit** (`MXMetricManager`) | Crash, hang and CPU-exception diagnostics delivered *to the app*, on device | No network, no SDK | **Add now.** Store payloads locally and include them in exports. |
| **User-initiated *Export diagnostics*** | A bundle of Butler's unified logs for this run (via `OSLogStore` scoped to the current process; earlier runs need the user to run `log collect`, so the dialog offers the command), the Chrome ring buffer, MetricKit payloads and release-gate percentiles. The user previews it, then saves or emails it. | The user decides, case by case | **Add for the pilot.** This is the main channel. |
| **Crash reporting service** (Sentry, SaaS or self-hosted) | Automatic crash reports with symbolication and grouping | Data leaves the Mac. The SDK's defaults and breadcrumbs need scrubbing (`beforeSend`, `beforeBreadcrumb`), and Sentry's docs don't say what PII it sends by default, so audit it. | **Later, only behind a separate, off-by-default "Send crash reports" consent, with an ADR.** Crash data only, no breadcrumbs or performance tracing. |
| **OpenTelemetry** to a collector (Grafana, Honeycomb and others) | Standard traces, metrics and logs | Swift traces are stable, but Swift metrics and logs are still in development. An in-app collector would break the no-listener rule. | **Dev and CI only.** For example, export `butler_runtime` spans during evals. Not in the shipped app. |
| **Apple Xcode Organizer crash reports** | Free symbolicated crashes | Only for App Store and TestFlight apps. Butler ships Developer ID and notarized, so it gets nothing. | **Not available.** |

If the pilot shows that exports are too slow to diagnose issues across many users, that's the signal to write the crash-reporting ADR. It should come with its own consent toggle, revocable like cloud consent, and should never be bundled into it.

## 7. Guardrails that keep it honest

- **Generator lint:** content-like field names and unknown events fail `build_events.py`, which CI runs like the token and copy checks.
- **Guard hooks:** extend `macos-guard.py` and `chrome-guard.py` to deny `print(` in Swift sources, `console.log` outside `src/lib/log.ts`, and `os_log` or `Logger` interpolation of non-catalogue values with `privacy: .public`.
- **Secret canaries:** each language gets a test that feeds a known secret through its paths and asserts it never appears in output. That means stderr for Python (it exists), the forwarded unified log for Swift, the ring buffer for Chrome, and the export bundle as a whole.
- **Schema parity:** the `LogRecord` schema joins `butler-contracts`, so the Swift, TypeScript and Python emitters are checked against the same fixtures.

## 8. Suggested phases

| Phase | Work | Risk |
|---|---|---|
| **O1** ✅ | Give `butler-bridge-host` an `os.Logger`. Forward runtime and Supervisor stderr into unified logging instead of dropping it. Add MetricKit. | Done 2026-12-03 (see below) |
| **O2** | Event catalogue, `LogRecord` schema, generator and lint. Generated emitters in all three languages. | Low; additive |
| **O3** | `cue.latency`, `picker.latency` and `cue.outcome` telemetry, plus the Diagnostics view | Low |
| **O4** | *Export diagnostics* bundle with a preview, including the Chrome ring buffer | Medium; needs a bridge message to pull the buffer (contract change) |
| **O5** | Optional: consented crash reporting (ADR first) | Medium; data leaves the Mac |
| **O6** | Optional: OpenTelemetry export in dev and CI for the runtime | Low; dev only |

**What O1 shipped.** `RuntimeLogForwarder` (`ButlerIntelligenceHost`) splits a sidecar's stderr into lines and accepts a line only if it matches `YYYY-MM-DD HH:MM:SS,mmm LEVEL {json}`, its `event` is a lowercase name, and every other key is in the runtime's allow-list with a scalar value (strings up to 64 characters). It re-serialises what it checked and logs it publicly; everything else, including tracebacks, is counted and dropped, never logged. A test keeps the Swift allow-list equal to `ALLOWED_KEYS` in `diagnostics.py`. `butler_supervisor.diagnostics` reuses that allow-list. `MetricKitCollector` saves MetricKit diagnostic payloads through `DiagnosticPayloadStore` to `~/Library/Application Support/Butler/Diagnostics` (directory `0700`, files `0600`, newest 20, refuses a symlink). Read everything with `/usr/bin/log stream --predicate 'subsystem == "com.metacogna.butler"'` (in zsh, plain `log` is a shell builtin).

Decisions to record before shipping: O4's bridge message (contract change), O5 (new consent, data leaves the Mac), and any `traceparent` in the envelope.

## Sources

- [OpenTelemetry for Swift: signal status](https://opentelemetry.io/docs/languages/swift/) and [the CocoaPods deprecation for OpenTelemetry Swift](https://opentelemetry.io/blog/2026/otel-swift-cocoapods-deprecation/)
- [OpenObserve: OpenTelemetry for Swift](https://openobserve.ai/opentelemetry/swift/)
- [Sentry for macOS: scrubbing sensitive data](https://docs.sentry.io/platforms/apple/guides/macos/data-management/sensitive-data/), [options](https://docs.sentry.io/platforms/apple/guides/macos/configuration/options/), and [data collected](https://docs.sentry.io/platforms/apple/data-management/data-collected)
- Repo: `.claude/rules/security.md`, `.agents/rules/{bridge,intelligence,macos}.md`, `docs/intelligence-runtime/security.md`, `docs/supervisor/PROCESS-LOG.md`, ADR-0018 (LangSmith tracing)
