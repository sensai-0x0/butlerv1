# Architecture decision records

One file per decision that is expensive to reverse or that a newcomer would otherwise relitigate. Manage them with the ADR tool rather than by hand:

```sh
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py new --title "..." --context "..." --decision "..." --consequences "..."
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py list
python3 .agents/skills/butler-adr-lifecycle/scripts/adr.py status 3 accepted --by "<your name>"
```

Agents create ADRs as **Proposed**; only a person moves one to Accepted, Rejected or Deprecated (`.agents/rules/engineering-intelligence.md`). Never edit a decided ADR's decision; supersede it with a new one. [template.md](template.md) shows the format.

**Numbering.** This is the only ADR series. ADR-0014 to ADR-0023 were first numbered 0001 to 0010 in a separate `docs/adr/` folder (intelligence runtime and Supervisor); they were renumbered on 2026-12-03 so every number is unique. Commits before then use the old numbers.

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
| [0014](0014-product-intelligence-runtime-is-a-python-sidecar-supervised-.md) | Product intelligence runtime is a Python sidecar supervised by Butler for Mac | Proposed |
| [0015](0015-butler-owns-canonical-conversation-state-behind-a-provider-n.md) | Butler owns canonical conversation state behind a provider-neutral interface | Proposed |
| [0016](0016-product-runtime-package-is-butler-runtime-isolated-from-engi.md) | Product runtime package is butler_runtime, isolated from engineering intelligence; contracts live in shared/schemas/runtime | Proposed |
| [0017](0017-swift-toolregistry-stays-the-single-tool-authority-the-runti.md) | Swift ToolRegistry stays the single tool authority; the runtime only proposes | Proposed |
| [0018](0018-developer-only-langsmith-tracing-of-runtime-model-calls-shap.md) | Developer-only LangSmith tracing of runtime model calls, shape-only by default | Proposed |
| [0019](0019-complexity-based-model-routing-across-fast-standard-and-deep.md) | Complexity-based model routing across fast, standard and deep tiers | Proposed |
| [0020](0020-sovereign-supervisor-service-and-store-butler-supervisor.md) | Sovereign Supervisor service and store (butler_supervisor) | Proposed |
| [0021](0021-per-turn-supervision-reasoning-card-product-memory-tiers-and.md) | Per-turn supervision, reasoning card, product memory tiers and person-approved lessons | Proposed |
| [0022](0022-behaviour-bundles-with-touch-id-approval-signed-promotion-an.md) | Behaviour bundles with Touch ID approval, signed promotion and pre-authorised rollback | Proposed |
| [0023](0023-supervisor-memory-hierarchy-with-epistemic-labels-separate-f.md) | Supervisor memory hierarchy with epistemic labels, separate from product memory | Proposed |
| [0024](0024-sensai-osint-governed-compounding-osint-investigations-as-a-.md) | sensai-osint: governed, compounding OSINT investigations as a plugin with an admin-only background mode | Proposed |
| [0025](0025-opt-in-double-control-launcher-via-a-flagschanged-only-globa.md) | Opt-in double-Control launcher for the Butler bar via a flagsChanged-only global monitor (first merged as a second ADR-0014) | Accepted |
| [0026](0026-engineering-memory-as-typed-records-with-links-authority-fir.md) | Engineering memory as typed records with links, authority-first retrieval and integrity checks | Proposed |
| [0027](0027-supervisor-memory-is-governed-like-engineering-memory-and-ma.md) | Supervisor memory is governed like engineering memory and maintained by three periodic loops | Proposed |
| [0028](0028-mem-agent-reviews-supervisor-memory-for-value-each-phase-epo.md) | mem_agent reviews Supervisor memory for value each phase epoch and edits it through amendment overlays | Proposed |
| [0029](0029-environment-scoped-credentials-and-transaction-correlated-mo.md) | Environment-scoped credentials and transaction-correlated model traces (first drafted as a second ADR-0024) | Proposed |
