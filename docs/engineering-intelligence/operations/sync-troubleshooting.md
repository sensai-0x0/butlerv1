# Troubleshoot Chrome ⇄ Mac sync

Start from what the user sees.

| Symptom | Likely cause | Check |
|---|---|---|
| Popup footer: **Mac offline** | Butler for Mac not running, host manifest missing, or extension ID mismatch | Is `Butler.app` running? Does `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json` exist, and does its `allowed_origins` contain the ID shown in `chrome://extensions`? |
| Console **Activity** shows no *In Chrome now* card | No bridge client connected, or Butler is paused in Chrome | Open the popup once; Chrome reconnects with backoff (1 s, 5 s, 15 s, 60 s, then 5 min). Paused Chrome sends no runs. |
| Nothing connects even with both apps running | The socket failed to bind | Console.app, subsystem `com.metacogna.butler`, category `bridge`. A stale `bridge.sock` is removed at start; a path over 104 bytes fails. |
| **Mac offline, N waiting** in the popup footer | Recordings in Chrome's outbox | They send on the next connect. `paused` or `storage_failed` keep them queued; `invalid_payload` stops resending and logs `Mac refused a saved workflow as invalid`. |
| Paused on the Mac but Chrome still listening | Chrome not connected when the push went out | Chrome takes the Mac's values on its next `hello_ack`. |
| Runs on the Mac look old | Activity is a debounced snapshot, and stale revisions are dropped | Chrome sends at most every 400 ms while connected. After a Chrome restart revisions start over; the Mac resets on `hello`. |
| A recording never reaches the Mac | The Mac answered `rejected` | `paused` or `storage_failed` keep it queued for the next connect. `invalid_payload` stops resending; the service-worker console logs `Mac refused a saved workflow as invalid`. |

## Logs

- **Chrome:** `chrome://extensions` → Butler → *service worker* → Console. Look for `bridge disconnected`, `bridge dropped malformed envelope`, `bridge refused to send malformed …`.
- **Mac:** Console.app, filter subsystem `com.metacogna.butler`. Look for `Rejected malformed activity_sync`, `Rejected malformed consent_update`, `Refused a workflow saved in Chrome`, `Rejected bridge peer due to UID mismatch`.

Neither side logs payload contents, by design. To see a payload, reproduce it as a fixture in `shared/bridge/fixtures/` and run the conformance tests ([`shared/bridge/README.md`](../../../shared/bridge/README.md)).

## Reproduce without both apps

```sh
cd core/macos && swift test --filter "BridgeSyncTests|BridgeContract|BridgePush"
cd core/chrome/workflow-mirror && bunx vitest run src/background/sync.test.ts src/background/bridge.test.ts src/contracts/bridge.test.ts
```
