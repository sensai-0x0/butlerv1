# 0006. Butler for Mac owns memory and consent; Chrome mirrors

- **Status:** Accepted (recording an existing decision)
- **Date:** 2026-12-02

## Context

Butler runs on several surfaces (Chrome now, VS Code and harnesses later). If each kept its own consent and memory, revoking learning in one would leave data in the others, and a user could not see in one place what Butler knows.

## Decision

- The Mac app holds the consent marker (Keychain, not synced to iCloud), the workflow library, corrections, and the audit log, in an encrypted local store.
- Surfaces mirror consent from `hello_ack` and pushed `consent_update`, keep only bounded working state, and send changes to the Mac. On conflict the Mac's value wins.
- Revocation anywhere bumps `consentGeneration` and purges learned data everywhere. A missing marker means learning is off.

## Alternatives considered

- **Each surface independent.** Simpler per surface, but no single kill switch and no single place to forget.
- **Cloud account.** Out of scope (Gen 3) and contrary to local-first.

## Consequences

- Chrome works offline with its last mirrored consent, which can be stale until it reconnects; the Mac's push makes that window short when both are running.
- A bug found while documenting this: turning learning off from Chrome bumped the Mac's generation but did not purge Mac memory. Fixed in `ButlerConsoleViewModel.syncConsentFromBridge`, tested by `ConsentPurgeTests`.
