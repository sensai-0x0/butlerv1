# Architecture decision records

One file per decision that is expensive to reverse or that a newcomer would otherwise relitigate. Manage them with the ADR tool rather than by hand:

```sh
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py new --title "..." --context "..." --decision "..." --consequences "..."
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py list
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py status 3 accepted --by "<your name>"
```

Agents create ADRs as **Proposed**; only a person moves one to Accepted, Rejected or Deprecated (`.agents/rules/engineering-intelligence.md`). Never edit a decided ADR's decision; supersede it with a new one. [template.md](template.md) shows the format.

**Numbering.** Butler has two ADR series that use the same numbers. This directory holds the product, bridge, Guided Goals and engineering-memory decisions. [`docs/adr/`](../../adr/) holds the intelligence runtime and Supervisor decisions (ADR-0001 to ADR-0010 there). So "ADR-0003" alone is ambiguous: always cite the directory with the number, e.g. "ADR-0011 in `docs/engineering-intelligence/adr/`".

| ADR | Decision | Status |
|---|---|---|
| [0001](0001-shared-design-tokens.md) | One token file generates the Chrome and Mac themes | Proposed |
| [0002](0002-bridge-sync-protocol.md) | Mac pushes consent; Chrome syncs activity by revision and saved recordings by outbox | Proposed |
| [0003](0003-shared-bridge-contract.md) | `shared/bridge/` is the protocol source of truth, with closed schemas and shared fixtures | Proposed |
| [0004](0004-naive-bayes-workflow-recognizer.md) | Name runs with an exported naive Bayes table, derived at read time | Proposed |
| [0005](0005-zod-and-zustand.md) | Zod validates every boundary; Zustand holds extension state | Proposed |
| [0006](0006-mac-owns-memory-and-consent.md) | Butler for Mac owns memory and consent; Chrome mirrors | Proposed |
| [0007](0007-system-font.md) | Both surfaces use the system font | Proposed |
| [0008](0008-guided-goals-runs-in-swift-butlercore-and-blueprints-are-dat.md) | Guided Goals runs in Swift ButlerCore; blueprints are YAML-authored data bundled as JSON | Accepted |
| [0009](0009-guided-goals-inference-is-on-device-only-in-the-mvp.md) | Guided Goals inference is on-device only in the MVP; no web research | Accepted |
| [0010](0010-goal-memory-is-a-product-store-isolated-from-engineering-int.md) | Goal memory is a product store isolated from engineering intelligence | Accepted |
| [0011](0011-memory-domain-separation-and-a-governed-engineering-memory-h.md) | Product and engineering memory are separate domains; engineering memory is a governed, typed hierarchy on PostgreSQL | Accepted |
| [0012](0012-agent-autonomy-grows-by-capability-behind-explicit-approval-.md) | Agent autonomy grows per capability behind explicit approval boundaries | Accepted |
| [0013](0013-three-memory-loops-fast-decisions-session-lessons-phase-insi.md) | Three memory loops: fast decisions, session lessons, phase insights at milestone completion | Accepted |
