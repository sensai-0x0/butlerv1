# Verify before commit

Run what your change touched; run everything before a PR. All commands are from the repo root unless a `cd` is shown.

## Chrome extension

```sh
cd core/chrome/workflow-mirror
bun install --frozen-lockfile
bun run lint        # eslint + design-token staleness
bun run typecheck
bun run test:unit   # unit, parity, bridge contract against shared/bridge/fixtures
bun run test:e2e    # builds, then drives the real popup in Chromium (light and dark)
```

## Butler for Mac

```sh
cd core/macos
swift build
swift test          # includes BridgeContractTests, BridgePushTests, BridgeSyncTests, ConsentPurgeTests
```

## Models

```sh
cd mlOps
uv run pytest -q
```

Retrain only if model inputs changed ([train-models.md](train-models.md)).

## Guards and contracts

```sh
python3 .agents/hooks/chrome-guard.py --scan core/chrome
python3 .agents/hooks/macos-guard.py --scan core/macos
python3 .agents/skills/butler-contracts/scripts/check_contracts.py
```

## Visual check (UI changes)

```sh
mkdir -p /tmp/butler-shots
(cd core/chrome/workflow-mirror && BUTLER_SCREENSHOTS=/tmp/butler-shots bun run test:e2e)
(cd core/macos && BUTLER_SCREENSHOTS=/tmp/butler-shots swift test --filter PanelSnapshot)
```

Compare `listening-*.png` with `mac-home-*.png` and `actions-*.png` with `mac-actions-*.png`. The two surfaces should share header, row and footer anatomy in both schemes.

## Done means

Every command exits 0, no test was skipped to get there, and any new behaviour has a test that fails without it.

## If e2e times out

Playwright timeouts under heavy machine load look like failures. Check `uptime`; if the load average is far above your core count, wait and rerun before debugging. A healthy run takes about 15 seconds.
