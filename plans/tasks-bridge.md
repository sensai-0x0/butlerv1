---
title: "butler-bridge (macOS ⇄ Chrome) — step-by-step task list"
source: docs/bridge-macos-chrome.md
linear_project: "Butler (P-SUN-7) — https://linear.app/sensai-org/project/butler-7a5330175e9f"
branch_flow: "test/* or feat/bridge-* off develop → merge to develop"
---

# butler-bridge: step-by-step tasks

Source of truth for the gaps: [`docs/bridge-macos-chrome.md`](../docs/bridge-macos-chrome.md). Section numbers below (§1–§7) refer to that doc.

**Rules for every task**
- **TDD.** Write the listed RED test first, watch it fail, then implement. When a characterization test pins today's behavior (marked *pinned*), change that test in the same commit as the fix.
- **Both sides.** A contract change updates `shared/schemas/`, the fixtures in `shared/schemas/fixtures/bridge/`, Zod (`src/contracts/`), and Swift (`ButlerCore/Contracts/`) together.
- **Gates before merge:**
  - Swift: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path core/macos` and `xcodebuild -project core/macos/Butler.xcodeproj -scheme Butler test`.
  - Chrome (`core/chrome/workflow-mirror/`): `bun run lint && bun run typecheck && bun run test && bun run test:e2e`, plus `bunx vitest run --coverage` (≥ 80%).
  - Repo root: `python3 .agents/hooks/chrome-guard.py --scan core/chrome`.
- **Privacy.** Never log, store, or send URLs, paths, or page text beyond what a payload schema explicitly allows.
- **Scope.** No Gen 3 actions. The only effects allowed are Mac-side `openWorkflowConsole` and open-existing.

---

## 0.0 [SUN-13] Test baseline ✅ (branch `test/bridge-contract`)
- [x] **0.1 Fix `swift test` compile.** Bring `InMemoryStore` (`Tests/ButlerCoreTests/ButlerCoreTests.swift`) up to the current `StorePort`, including `purgeAllLocalHistory()`.
- [x] **0.2 Shared fixtures.** `shared/schemas/fixtures/bridge/{valid,invalid}/`: one valid envelope per message type and 10 invalid ones, each breaking a single schema rule.
- [x] **0.3 Swift contract tests** (`Tests/ButlerMacHostTests/BridgeContractTests.swift`, also in the Xcode `ButlerTests` target):
  - [x] 0.3.1 Valid fixtures decode and re-encode to identical JSON, and the fixtures cover every `MessageType`.
  - [x] 0.3.2 Swift enums and encoded keys match `BridgeEnvelope.schema.json`; optional `butlerInitiated` is omitted when nil.
  - [x] 0.3.3 Invalid fixtures: structural errors are rejected. *Pinned:* Swift still accepts `wrong_protocol_version`, `empty_msg_id`, `negative_generation`, `extra_top_level_field`.
  - [x] 0.3.4 Framing: little-endian length prefix, in-order round-trip over a pipe, clean EOF returns nil, zero and > 1 MiB lengths rejected, truncated header or body rejected, the shim's status frame is not an envelope.
  - [x] 0.3.5 Server handling: hello_ack carries consent; wrong protocol version is dropped; Mac-only types sent by a client are ignored; offer vs clear by origin (*pinned* §4); offer for a selection; unknown choice ignored; dismiss followed by open returns `stale-context`; execute_action stamps `butlerInitiated`; consent_update (full and partial) is applied and shows up in the next hello_ack.
  - [x] 0.3.6 Live socket: directory 0700, socket 0600, `stop()` removes the socket; restart replaces a stale socket file; several exchanges on one connection; two clients at once; a malformed frame closes the connection (*pinned* §6).
- [x] **0.4 Chrome tests** (Vitest):
  - [x] 0.4.1 `src/contracts/bridge.test.ts`: Zod accepts the valid fixtures unchanged and rejects every invalid one; Zod enums, keys, and required fields match the JSON Schema; `makeEnvelope` behavior.
  - [x] 0.4.2 `src/background/bridge.test.ts` (fake `connectNative` port): hello first; hello_ack → connected and the Mac generation is adopted; only one port at a time; inbound validation drops five kinds of bad frame; `send` before connect and when the post throws; backoff 1 s/5 s/15 s/60 s/5 min; backoff resets on ack; a throwing `connectNative`; no doubled retries; quiet offline when there is no `lastError`.
  - [x] 0.4.3 Coverage scope includes both bridge modules (100%); added `@vitest/coverage-v8`.

---

## 1.0 [SUN-14] Setup and identity (§1) ✅ (branch `feat/sun-14-bridge-setup`, merged to develop)
- [x] **1.1 [SUN-20] Pin the extension ID**
  - [x] 1.1.1 Generate a dev RSA keypair. Commit only the public key (base64 DER) and keep the private key out of git (add it to `.gitignore`, record its location in `core/chrome/AGENTS.md`).
  - [x] 1.1.2 Set `manifest.key` in `wxt.config.ts` for the dev and prod builds of the local pilot.
  - [x] 1.1.3 Export the derived ID as `BUTLER_EXTENSION_ID` in `src/contracts/bridge.ts` and mirror it in Swift (`ButlerCore`).
  - [x] 1.1.4 RED test (Vitest): an ID computed from `manifest.key` equals `BUTLER_EXTENSION_ID`. RED test (e2e): the `extensionId` fixture equals `BUTLER_EXTENSION_ID`.
- [x] **1.2 [SUN-21] Make manifest install testable** (refactor first)
  - [x] 1.2.1 Inject the base directory: `installNativeMessagingManifest(helperPath:allowedOrigins:hostsDirectories:)` and `resolveBundledHelperPath(bundle:)`.
  - [x] 1.2.2 RED tests: writes valid JSON with `type: stdio`, an absolute `path`, and exactly one `allowed_origins` entry ending in `/`; rejects relative helper paths and non-`chrome-extension://` origins; atomic write; file mode 0644 inside a 0755 directory.
- [x] **1.3 [SUN-22] Automatic install on first run and every launch**
  - [x] 1.3.1 On launch, compare the manifest on disk with the expected one (helper path and pinned origin) and rewrite it if it differs. Log the outcome category only.
  - [x] 1.3.2 Keep the console's paste-ID field as an "Advanced: extra extension ID" override that adds to `allowed_origins`.
  - [x] 1.3.3 RED tests: no manifest → written; stale path → rewritten; already correct → untouched (mtime unchanged); write failure → surfaced to the view model, no crash.
- [x] **1.4 [SUN-23] Every Chromium-family browser**
  - [x] 1.4.1 Table of host-manifest folders: Google Chrome, Chrome Canary, Chromium, Microsoft Edge, Brave, Vivaldi. (Arc not covered; Chrome for Testing skipped on purpose, as Playwright owns it.) Write only where the browser's Application Support folder exists.
  - [x] 1.4.2 RED test: given a fake home with Chrome and Chromium folders, exactly those two receive manifests.
- [x] **1.5 [SUN-24] Specific offline reasons**
  - [x] 1.5.1 Schema: add a `host_status` envelope type (payload `{ status: "mac_not_running" }`), or a separate `BridgeHostStatus` schema; update the fixtures. The shim emits a valid frame.
  - [x] 1.5.2 Extend `BridgeStatus` to `offline` + `reason: not_installed | not_allowed | mac_not_running | unknown`, mapped from `lastError` text and the status frame.
  - [x] 1.5.3 Popup `SyncNote`: one line of setup guidance per reason, with an accessible name.
  - [x] 1.5.4 RED tests: update the *pinned* `rejectsNonEnvelopeJSON` (Swift) and the "non-envelope status frame" case (Vitest); add a test for each `lastError` mapping; e2e checks the offline copy.
- [x] **1.6 [SUN-25] Docs:** update `docs/activating-chrome.md` (remove the manual ID step and the different-IDs gotcha) and `docs/bridge-macos-chrome.md` §1.

## 2.0 [SUN-15] Typed payload contracts (§5) ✅ (branch `feat/sun-15-typed-payloads`)
- [x] **2.1 [SUN-26] One payload schema per message type** in `shared/schemas/bridge/`: `Hello`, `HelloAck`, `ContextEvent`, `CandidateOffer`, `CandidateClear`, `PreviewDecision`, `ExecuteAction`, `ActionResult`, `ConsentUpdate`, `HostStatus` (all `additionalProperties: false`).
- [x] **2.2 [SUN-27] Fixtures:** add an invalid payload variant for each type (missing field, wrong type, extra field) under `shared/schemas/fixtures/bridge/invalid-payload/`.
- [x] **2.3 [SUN-28] Tighten envelope validation in Swift:** a custom `init(from:)` that rejects `protocolVersion != 1`, empty `msgId`, negative `generation`, and unknown top-level keys. Updated `invalidFixturesPartition` with zero remaining known gaps.
- [x] **2.4 [SUN-29] Typed payloads in Swift:** `BridgePayload` enum keyed by message type; replaced ad hoc `payload["x"]?.stringValue` reads in `BridgeServerActor`.
- [x] **2.5 [SUN-30] Typed payloads in Zod:** a discriminated union on `type`; `BridgeClient` and `controller.handleEnvelope` consume the typed payloads (folded `MacConsentSchema` into `HelloAck`/`ConsentUpdate`).
- [x] **2.6 [SUN-31] Correlation and versioning**
  - [x] 2.6.1 Add optional `inReplyTo` (msgId) to the envelope schema; replies set it (`candidate_offer.inReplyTo === context_event.msgId`).
  - [x] 2.6.2 An unsupported `protocolVersion` gets a `hello_ack` with `{ supportedVersions: [1] }` instead of silence; Chrome shows `"Update Butler..."` (`update_required`). Updated `dropsUnsupportedVersion` -> `unsupportedVersionNegotiatesSupportedVersions`.
- [x] **2.7 [SUN-32] Gate:** both suites validate every fixture against the per-type schemas.

## 3.0 [SUN-16] Mac push channel and consent broadcast (§2) ✅ (branch `feat/sun-16-bridge-push`, merged to develop)
- [x] **3.1 [SUN-33] Connection registry**
  - [x] 3.1.1 Swap the per-frame semaphore loop for an `AsyncStream` reader per connection, plus one serial writer per connection (§6, removes `nonisolated(unsafe)`).
  - [x] 3.1.2 Track connections in the actor (id → writer, `sourceClient` learned from `hello`); remove them on EOF or error.
  - [x] 3.1.3 RED tests: two clients connected → `connectionCount == 2`; one closes → 1; a write to a closed client doesn't affect the others.
- [x] **3.2 [SUN-34] `broadcast(_:)` API** on `BridgeServerActor`, with an optional `sourceClient` filter.
- [x] **3.3 [SUN-35] Consent broadcast**
  - [x] 3.3.1 Menu-bar Pause/Resume and the console's learning toggle call `broadcast(consent_update)` with `enabled`, `learningEnabled`, `consentGeneration`.
  - [x] 3.3.2 A `consent_update` that arrives from Chrome is re-broadcast to the *other* clients.
  - [x] 3.3.3 RED test (live socket): a client receives an unsolicited `consent_update` within 100 ms of `setButlerEnabled(false)`.
  - [x] 3.3.4 RED test (Vitest): an unsolicited `consent_update` with a higher `consentGeneration` triggers `forget-learning` and stops recording.
- [x] **3.4 [SUN-36] Candidate lifecycle push:** expiry (2 min), generation bumps, and Mac-side dismiss broadcast `candidate_clear` with the current `generation`. RED test with an injected `FakeClock`.
- [x] **3.5 [SUN-37] Generation sync:** every Mac push carries `generation`; Chrome adopts the highest it has seen. RED test: a stale-generation `candidate_offer` is ignored.
- [x] **3.6 [SUN-38] Robust reads (§6):** a decode failure logs `bridge.frame_rejected` (category only), skips the frame, and keeps the connection open. Update the *pinned* `malformedFrameClosesConnection` to expect a following `hello` to still get an ack. Framing errors still close the connection.

## 4.0 [SUN-17] Candidate rule in ButlerCore (§4)
- [ ] **4.1 [SUN-39] Decide the Chrome signal** (product decision, record it in `core/chrome/PRD.md`): usual-next-page transition, an explicit selection captured with a user gesture, or both.
- [ ] **4.2 [SUN-40] Move the rule** out of `BridgeServerActor.handleEnvelope` into `ButlerCore/Rules/ChromeContextRule.swift`, a pure function of (`SourceSnapshot`, profile, clock).
- [ ] **4.3 [SUN-41] Rule thresholds**, reusing the usual-next defaults: ≥4 of the latest 10 transitions in 14 days, ≥3 to the same target across ≥2 calendar days, ≥75% share. Never offer on every transition.
- [ ] **4.4 [SUN-42] RED tests:** GitHub, ChatGPT, and Claude can produce offers once the thresholds are met; Notion/Linear/Docs no longer offer unconditionally (update the *pinned* `offerForSupportedOrigin` / `clearForUnsupportedOrigin`); abstain when learning is off.
- [ ] **4.5 [SUN-43] Chrome sends `selectionText` only** after an explicit user gesture, never on its own; capped length; never logged. Vitest + e2e test.

## 5.0 [SUN-18] Offers and decisions in Chrome (§3)
- [ ] **5.1 [SUN-44] Store:** add an `offer` state (`candidateId`, `targetSummary`, `reason`, `expiresAtMs`, `generation`) and a reducer for `candidate_offer`, `candidate_clear`, and `action_result`; stale generations are ignored. Unit tests first.
- [ ] **5.2 [SUN-45] Toolbar badge:** `1` while an offer is live; cleared on clear, expiry, or pause. Test with a fake `browser.action`.
- [ ] **5.3 [SUN-46] Popup offer row:** reason on request, then **Open** / **Dismiss**; Esc cancels without dismissing or teaching. Keyboard-only and screen-reader labels.
- [ ] **5.4 [SUN-47] Send decisions:** Open → `execute_action`, Dismiss → `preview_decision {choice: "dismiss"}`, Esc → `preview_decision {choice: "cancel"}`. Never learn from these (`butlerInitiated`).
- [ ] **5.5 [SUN-48] `action_result`:** show the status (`opened`, `stale-context`, …) inline and suppress learning from the navigation that follows.
- [ ] **5.6 [SUN-49] e2e:** a fake host injects `candidate_offer` → the popup shows the offer → Dismiss sends the right frame.

## 6.0 [SUN-19] Integration and end-to-end (§7)
- [ ] **6.1 [SUN-50] Make the socket path overridable** in the shim and server (`BUTLER_BRIDGE_SOCKET`, honored only in debug builds) so tests never touch `~/Library`.
- [ ] **6.2 [SUN-51] Shim integration test (Swift):** start a server on a temporary socket, spawn the built `butler-bridge-host` with stdio pipes, and round-trip `hello` → `hello_ack`. Also: no server → a status frame and exit 0; an oversize stdin frame → exit without relaying.
- [ ] **6.3 [SUN-52] Fake native host for e2e:** a small bun script speaking Native Messaging stdio and scripted from the test; install its manifest into Playwright Chromium's `NativeMessagingHosts` folder for the test run only.
- [ ] **6.4 [SUN-53] e2e flows:** sync line → connected; Mac pushes pause → popup shows paused; offer → Dismiss → frame observed.
- [ ] **6.5 [SUN-54] CI:** run the Swift suites on the macOS runner and Vitest + Playwright on the Chrome job; publish coverage; fail the build under 80%.
- [ ] **6.6 [SUN-55] Manual pilot check:** real Chrome + `make app`, following `docs/activating-chrome.md` end to end; record the result in `core/chrome/STATE.md` and `core/macos/STATE.md`.

---

## Order and dependencies

```
0.0 ✅ ─► 1.0 ─► 2.0 ─► 3.0 ─► 4.0 ─► 5.0
                   └──────────────► 6.1–6.3 (can start after 1.2)
6.4 needs 3.0 + 5.0 · 6.5 can land any time after 0.0
```
