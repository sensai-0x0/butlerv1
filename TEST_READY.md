# Test Readiness Report — Butler Chrome MV3 Extension (`E2E_TRACK`)

**Worktree:** `/Users/nullzero/Metacogna/butler/.worktrees/chrome` (branch `feat/m3-chrome-extension`)  
**Suite Location:** `core/chrome/workflow-mirror/tests/e2e-suite/`  
**Status:** **READY FOR INCREMENTAL MILESTONE & `FINAL` PHASE 1 EXECUTION** (`246` tests discovered; `19/19` non-Chromium `@M0` tests verified passing in sandbox; Chromium launch tests require `BypassSandbox: true` and `M1`–`M4` feature tests await `M1`–`M4` completion).

---

## 1. Exact Runner & Verification Commands

### Static, Lint & Guardrail Checks (Sandbox-Safe)
```bash
cd /Users/nullzero/Metacogna/butler/.worktrees/chrome/core/chrome/workflow-mirror
node ./node_modules/.bin/tsc --noEmit
node ./node_modules/.bin/tsc --noEmit --erasableSyntaxOnly
node ./node_modules/.bin/eslint tests/e2e-suite --max-warnings=0
python3 /Users/nullzero/Metacogna/butler/.worktrees/chrome/.agents/hooks/chrome-guard.py --scan /Users/nullzero/Metacogna/butler/.worktrees/chrome/core/chrome
node ./node_modules/.bin/playwright test --project=e2e-suite --list
```

### Progressive Milestone Execution (Requires `BypassSandbox: true` for Chromium Launch)
```bash
# M0 baseline (20 tests: 19 contract/CLI/guard + 1 Chromium harness test T1-F02-05)
/Users/nullzero/Library/Application Support/reflex/bun/bin/bun run --cwd /Users/nullzero/Metacogna/butler/.worktrees/chrome/core/chrome/workflow-mirror exec playwright test --project=e2e-suite --grep "@M0"

# M0 + M1 (83 tests), M0–M2 (139 tests), M0–M3 (186 tests), Full Suite (246 tests)
/Users/nullzero/Library/Application Support/reflex/bun/bin/bun run --cwd /Users/nullzero/Metacogna/butler/.worktrees/chrome/core/chrome/workflow-mirror exec playwright test --project=e2e-suite
```

### Sandbox-Safe Non-Chromium `@M0` Verification (19 tests)
```bash
cd /Users/nullzero/Metacogna/butler/.worktrees/chrome/core/chrome/workflow-mirror
node ./node_modules/.bin/playwright test --project=e2e-suite --grep "T1-F01|T2-F01|T1-F02-01|T1-F02-02|T1-F02-03|T1-F02-04|T2-F02-01|T2-F02-02|T2-F02-03|T2-F02-04|T2-F02-05"
```

---

## 2. Coverage Summary (Verified via `--project=e2e-suite --list`)

| Tier | File | Count | Threshold | Milestone Distribution |
|---|---|---|---|---|
| Tier 1 (Feature Coverage) | `tests/e2e-suite/tier1-feature-coverage.spec.ts` | **105** | `>= 105` | `M0: 10, M1: 30, M2: 25, M3: 20, M4: 20` |
| Tier 2 (Boundary & Corner) | `tests/e2e-suite/tier2-boundary-corner.spec.ts` | **105** | `>= 105` | `M0: 10, M1: 30, M2: 25, M3: 20, M4: 20` |
| Tier 3 (Cross-Feature Pairwise) | `tests/e2e-suite/tier3-cross-feature.spec.ts` | **24** | `>= 21` | `M1: 3, M2: 6, M3: 7, M4: 8` |
| Tier 4 (Real-World Scenarios) | `tests/e2e-suite/tier4-real-world.spec.ts` | **12** | `>= 11` | `M4: 12` |
| **Total** | **4 spec files (+ 4 harness modules)** | **246** | **`>= 242`** | **`M0: 20, M1: 63, M2: 56, M3: 47, M4: 60`** |

**Latest Verified Run Results:**
- `tsc --noEmit`: **PASS** (`0` errors).
- `tsc --noEmit --erasableSyntaxOnly`: **PASS** in `tests/e2e-suite/**` (`0` errors in `tests/e2e-suite/**`; 2 pre-existing `TS1294` parameter-property errors in `src/background/{bridge,windows}.ts`).
- `eslint tests/e2e-suite --max-warnings=0`: **PASS** (`0` errors, `0` warnings).
- `chrome-guard.py --scan core/chrome`: **PASS**.
- `playwright test --project=e2e-suite --list`: **246 tests in 4 files**.
- Sandbox-safe `@M0` subset (19 non-Chromium tests): **19/19 PASS**.
- Chromium-launching `@M0` test (`T1-F02-05`) and `@M1`–`@M4` tests: require `BypassSandbox: true` (`T1-F02-05` at M0; `@M1`–`@M4` await M1–M4 implementation completion and `FINAL` Phase 1).

---

## 3. 21-Feature Readiness Checklist

| # | Feature | Milestone | Tier 1 | Tier 2 | Tier 3 | Tier 4 | Current Status |
|---|---|---|---|---|---|---|---|
| F01 | Strict TS + Zod Contract Mirrors (`0.2`) | `@M0` | 5 | 5 | — | 1 | **10/10 Active & Verified Passing** |
| F02 | Bun + React 19 + WXT + Test/A11y Scaffold (`0.3`) | `@M0` | 5 | 5 | — | 1 | **9/10 Verified Passing in Sandbox** (`T1-F02-05` Chromium requires `BypassSandbox: true`) |
| F03 | Least-Privilege MV3 `manifest.json` (`1.1`) | `@M1` | 5 | 5 | 2 | 3 | Authored; awaiting M1 build + Chromium run |
| F04 | Explicit User Entry Points (`1.2`) | `@M1` | 5 | 5 | 1 | 2 | Authored; awaiting M1 implementation + Chromium run |
| F05 | `TabContextAdapter` & `BrowserSnapshot` (`1.3`) | `@M1` | 5 | 5 | 3 | 5 | Authored; awaiting M1 implementation + Chromium run |
| F06 | `SessionController` State Machine (`1.3`) | `@M1` | 5 | 5 | 4 | 2 | Authored; awaiting M1 implementation + Chromium run |
| F07 | Quiet Action Badge & `Esc`-Safe Popup (`1.4`) | `@M1` | 5 | 5 | 4 | 4 | Authored; awaiting M1 implementation + Chromium run |
| F08 | `Client call — December 1` Fixture & 7-Case Smoke (`1.5`) | `@M1` | 5 | 5 | — | 1 | Authored; awaiting M1 implementation + Chromium run |
| F09 | `BridgeClient` (`connectNative`) (`2.1`) | `@M2` | 5 | 5 | 4 | 5 | Authored; awaiting M2 implementation + Chromium run |
| F10 | Side Panel Workflow Console (`2.2`) | `@M2` | 5 | 5 | 6 | 6 | Authored; awaiting M2 implementation + Chromium run |
| F11 | `ChromeActionRunner` & `butlerInitiated` (`2.3`) | `@M2` | 5 | 5 | 2 | 4 | Authored; awaiting M2 implementation + Chromium run |
| F12 | Connector Badge & Scoped Connectors (`2.4`) | `@M2` | 5 | 5 | 3 | 3 | Authored; awaiting M2 implementation + Chromium run |
| F13 | End-to-End Browser Vertical Gate (`2.5`) | `@M2` | 5 | 5 | 2 | 3 | Authored; awaiting M2 implementation + Chromium run |
| F14 | Isolated-World `CSS.highlights` Renderer (`3.1`) | `@M3` | 5 | 5 | 3 | 3 | Authored; awaiting M3 implementation + Chromium run |
| F15 | Fail-Closed W3C Web Annotation Anchoring (`3.2`) | `@M3` | 5 | 5 | 2 | 2 | Authored; awaiting M3 implementation + Chromium run |
| F16 | Explicit `Butler: Inspect Selection` (`3.3`) | `@M3` | 5 | 5 | 2 | 2 | Authored; awaiting M3 implementation + Chromium run |
| F17 | WCAG 2.2 & Screen-Reader QA (`3.4`) | `@M3` | 5 | 5 | 2 | 1 | Authored; awaiting M3 implementation + Chromium run |
| F18 | SW Sleep/Wake Resilience (`4.1`) | `@M4` | 5 | 5 | 2 | 2 | Authored; awaiting M4 implementation + Chromium run |
| F19 | Graceful macOS-Offline Handling (`4.2`) | `@M4` | 5 | 5 | 2 | 2 | Authored; awaiting M4 implementation + Chromium run |
| F20 | Latency, Privacy & Safety Audit (`4.3`) | `@M4` | 5 | 5 | 3 | 7 | Authored; awaiting M4 implementation + Chromium run |
| F21 | Cross-Tool Pilot & CWS/CRX Packaging (`4.4`) | `@M4` | 5 | 5 | 1 | 2 | Authored; awaiting M4 implementation + Chromium run |
