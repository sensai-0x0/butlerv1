# Architecture decision records

One file per decision that is expensive to reverse or that a newcomer would otherwise relitigate. Copy [template.md](template.md), take the next number, and link it here. Never edit a decided ADR's decision; supersede it with a new one.

| ADR | Decision | Status |
|---|---|---|
| [0001](0001-shared-design-tokens.md) | One token file generates the Chrome and Mac themes | Accepted |
| [0002](0002-bridge-sync-protocol.md) | Mac pushes consent; Chrome syncs activity by revision and saved workflows by outbox | Accepted |
| [0003](0003-shared-bridge-contract.md) | `shared/bridge/` is the protocol source of truth, with closed schemas and shared fixtures | Accepted |
| [0004](0004-naive-bayes-workflow-recognizer.md) | Name runs with an exported naive Bayes table, derived at read time | Accepted |
| [0005](0005-zod-and-zustand.md) | Zod validates every boundary; Zustand holds extension state | Accepted |
| [0006](0006-mac-owns-memory-and-consent.md) | Butler for Mac owns memory and consent; Chrome mirrors | Accepted |
| [0007](0007-system-font.md) | Both surfaces use the system font | Accepted |
