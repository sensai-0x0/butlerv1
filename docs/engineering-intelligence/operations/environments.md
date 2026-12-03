# Environments, configuration and secrets

Use this when you add a setting that differs between development, staging and production, when you set up provider keys on a new machine, or when a build picks up the wrong environment. The decision is recorded in [ADR-0024](../adr/0024-environment-scoped-credentials-and-transaction-correlated-mo.md).

## Which environment am I in?

| Surface | development | staging | production |
|---|---|---|---|
| Butler.app | Debug build, no `BUTLER_ENV` (`.envrc` sets `development`) | Debug build, `BUTLER_ENV=staging` | Every signed release build. `BUTLER_ENV` is ignored. Unknown debug values fail closed to production. |
| Chrome extension | `bun run dev` | `bun run build:staging` → `.output/chrome-mv3-staging` | `bun run build` → `.output/chrome-mv3` |
| Runtime (`butler_runtime`) | Inherits from Butler.app: `--log-level` and `--langsmith-*` flags. The runtime never reads env vars or files for config. | same | same (tracing is forced off) |

## Non-secret settings: `config/`

- `config/defaults.yaml` holds shared values. `config/<environment>.yaml` contains overrides only.
- `config/schema.json` is closed: an unknown key fails the build.
- `shared/config/build_config.py` deep-merges the layers and validates them. It also rejects secret-shaped values and enforces these invariants:
  - production reads the Keychain only, never traces, and keeps the `com.metacogna.butler` service;
  - only development may use dotenv;
  - Keychain services and data directories are unique per environment.
- The builder generates these files. Never edit them:
  - `core/macos/Sources/ButlerMacHost/Configuration/Generated/AppConfig+Environments.generated.swift`. `AppEnvironment.config` selects one entry.
  - `core/chrome/workflow-mirror/src/config/config.generated.ts`. `src/config/index.ts` selects one by WXT mode.
  - `shared/config/environments.generated.json`, read by `butler_env.py`.
  - `.env.development.example`, which contains key names only. The builder refuses to overwrite a hand-written file.

```sh
uv run --with pyyaml --with jsonschema python3 shared/config/build_config.py          # regenerate
uv run --with pyyaml --with jsonschema python3 shared/config/build_config.py --check  # CI
uv run --with pyyaml --with jsonschema --with pytest pytest -q shared/config/tests
```

To add a setting:
1. Add it to `schema.json` and `defaults.yaml`.
2. Override it per environment only where needed.
3. Extend the renderer for each surface that consumes it.
4. Regenerate.

## Secrets

Secrets never go in `config/`, `.envrc`, argv, or the runtime's environment.

| Environment | Where keys live | Who reads them |
|---|---|---|
| development | `.env`, then `.env.development` (gitignored) | `DotenvCredentialStore`, in-process, debug builds only |
| staging | Keychain service `com.metacogna.butler.staging` | `KeychainService` |
| production | Keychain service `com.metacogna.butler` | `KeychainService` |

Every key reaches the runtime through the per-call `host.credentials.get` broker, and only while cloud consent is on.

```sh
python3 shared/config/butler_env.py instructions --env development   # step-by-step, per environment
python3 shared/config/butler_env.py check --env staging              # present/missing, never values
```

## direnv

`.envrc` exports only `BUTLER_ENV`. Approve it yourself with `direnv allow` after reading it. Don't add `dotenv` to it: that would export every key into each child process.

## Done looks like

- `build_config.py --check` passes.
- `butler_env.py check --env <env>` shows each provider you use as `set`.
- The launcher logs `Butler environment: <env>` (`log stream --predicate 'subsystem == "com.metacogna.butler"'`).
