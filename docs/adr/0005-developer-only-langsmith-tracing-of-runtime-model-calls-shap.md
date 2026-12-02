# ADR-0005: Developer-only LangSmith tracing of runtime model calls, shape-only by default

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

Developers need to see model-call behaviour (latency, first-token time, tokens, errors, prompt versions) while building the runtime. LangSmith is a third-party service, and repo rules say logs carry shape, not content, and never leave the Mac without consent. The P7 trace record in EncryptedStore remains Butler's source of truth.

## Decision

butler_runtime can wrap every provider in TracedProvider, which opens one LangSmith llm run per generate/stream call through an explicit langsmith.Client (no ambient env config). It is enabled only by --langsmith-project (key never on disk in plaintext, never in argv or env: the runtime requests it over host.credentials.get and CredentialBroker reads it from the macOS Keychain only when the launch enabled dev tracing), optional --langsmith-endpoint (https only) and --langsmith-workspace-id. Inputs and outputs are shape-only by default: message/part counts, Butler tool names, finish reason, usage_metadata, latency, first-token latency. Prompts, completions, tool arguments and context are sent only with --langsmith-include-content. The SDK is an optional 'tracing' extra, uploads run on its background thread, failures are logged by class and never affect model calls, and LANGSMITH_REVISION_ID is pinned so the SDK never shells out to git. Release builds never pass these flags; the Swift LangSmithTracingOptions helper exists only for developmentUV launches.

## Consequences

Developers get LangSmith traces for runtime calls without changing product privacy. Content tracing is an explicit, per-launch decision. Adds an optional dependency and a dev-only code path that tests cover with a stub HTTP session (endpoint, auth header, workspace, project, redaction, no subprocess, outage tolerance).

## Alternatives considered

LangSmith @traceable decorators with LANGSMITH_* env (rejected: ambient env config and content by default); OpenTelemetry exporter (deferred: no OTel backend in use yet); tracing in Swift (rejected: model calls happen in the runtime).
