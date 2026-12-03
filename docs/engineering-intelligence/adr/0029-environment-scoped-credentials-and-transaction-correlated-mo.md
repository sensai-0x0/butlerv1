# ADR-0029: Environment-scoped credentials and transaction-correlated model traces

- **Status:** Proposed
- **Date:** 2026-12-03
- **Deciders:** _pending human review_

## Context

Butler for Mac runs debug builds against local developer keys, but release builds must never read a repository dotenv file or reuse developer Keychain items. LangSmith tracing also needs one stable transaction identifier across tool rounds, plus a versioned metadata contract that names routing, model, timing, and content inclusion.

## Decision

Resolve one AppEnvironment at launch: debug defaults to development and may select staging or production with BUTLER_ENV; unknown values fail closed to production, and release builds are always production. Each environment has its own Keychain service and application-support directory. Development reads .env and .env.development into an in-memory DotenvCredentialStore; staging and production use the non-synced Keychain. Both stores sit behind the existing per-call host.credentials.get broker, so no key enters the runtime environment, argv, or logs. A LangSmith key in development enables tracing with LANGSMITH_PROJECT (default butler-runtime-dev) and explicit content opt-in. The runtime stamps a transaction UUID on each logical request, reuses it across tool rounds, sets it as the LangSmith trace id, and emits metadata validated by shared/schemas/runtime/ModelTraceMetadata.schema.json.

### Amendment (2026-12-03): layered non-secret configuration

Non-secret, per-environment values (Keychain service, data directory, credential source, provider key names and Keychain accounts, log levels, LangSmith defaults) move out of Swift literals into `config/defaults.yaml` + `config/<environment>.yaml`. These are validated against `config/schema.json`, and `shared/config/build_config.py` enforces production invariants. The build step generates per-surface code (Swift `AppConfig`, Chrome `config.generated.ts`, a JSON copy for tooling), so signed builds never parse YAML at runtime. Chrome selects its config by WXT mode. The runtime still receives settings only as launch flags (`--log-level`). Secrets stay out of `config/`. `shared/config/butler_env.py` prints per-environment setup steps and checks presence without printing values. `.envrc` exports only `BUTLER_ENV` and never loads dotenv. Alternative rejected: a YAML parser in the app and the extension, because it adds a runtime dependency and lets a stray file change a signed build.

## Consequences

Debug launches are convenient and isolated; release builds cannot drift into development. Two credential backends and two sets of Keychain/app-support state must be supported. Tests cover environment resolution, dotenv parsing and redaction, broker grants, trace-schema validation, transaction reuse, and LangSmith payload grouping; docs/intelligence-runtime/security.md and evaluation.md describe the sources.

## Alternatives considered

Shell-exported API keys (rejected: keys enter the runtime environment and child processes); a dotenv parser inside the runtime (rejected: violates the runtime's no-keys-from-env-or-disk rule); a single Keychain namespace for every environment (rejected: dev and production secrets and consent would mix); per-call random trace ids (rejected: tool rounds would not group under one transaction).
