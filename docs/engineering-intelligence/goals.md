# Guided Goals

The user names an outcome, picks a **blueprint**, answers discovery questions, and approves a personalised plan. Butler then helps complete each stage and its documents. The user makes every decision; deterministic Swift decides when a stage is ready, stale, or done.

Decisions: [ADR-0008](adr/0008-guided-goals-runs-in-swift-butlercore-and-blueprints-are-dat.md) (Swift core, blueprints as data), [ADR-0009](adr/0009-guided-goals-inference-is-on-device-only-in-the-mvp.md) (on-device only), [ADR-0010](adr/0010-goal-memory-is-a-product-store-isolated-from-engineering-int.md) (isolated goal memory).

## Pieces

| Piece | Where | Owns |
|---|---|---|
| Blueprint schema | `shared/schemas/GoalBlueprint.schema.json` | The contract for a reusable goal definition |
| Blueprint sources | `shared/blueprints/**/*.yaml` → `build_blueprints.py` | Human-authored YAML, validated and emitted as canonical JSON |
| Bundled blueprints | `core/macos/Sources/ButlerMacHost/Resources/Blueprints/*.json` | Generated; never edit by hand |
| Domain | `core/macos/Sources/ButlerCore/Goals/` | Blueprint types, validator, registry, planner, state machine, documents. Platform-free |
| Host | `core/macos/Sources/ButlerMacHost/Goals/` | Bundle loading, encrypted persistence, on-device capability adapters |
| UI | `core/macos/Sources/ButlerMacHost/UI/Goals/` | The Studio's Goals section and Library → Blueprints |

## Rules that keep it safe

- A model can draft, interpret, and suggest. Only a user action moves a stage to `approved`.
- Readiness is computed from the plan graph, never stored.
- Any change to an answer, assumption, or approved upstream stage bumps the goal's generation and marks downstream approved work `stale`. Stale results can't advance state.
- Every value carries provenance: told by the user, assumed, estimated by a model, or recommended.
- Tax, legal, insurance, and financial-forecast stages need a professional-review acknowledgement before approval.
- The only effect outside Butler's store is a document export: the registered `goals.export_document` tool (low-risk write, preview and approval), done by `GoalDocumentExporter` with `SafeValidator` checks, after the user approves a preview and picks a folder. It never overwrites a file. `ActionRunner` is not involved because it only opens candidates.

## How a goal moves

```
discovery ──proposePlan──► planProposed ──approvePlan──► active ──(every stage approved)──► completed
   ▲ answers              ▲ plan-deciding answer changed ┘   │ reopen / answer change
   └──────────────────────┴──────────────────────────────────┘
stage: blocked → ready → inProgress → awaitingReview → approved      (blocked/ready are computed)
                              ▲  requestChanges ┘          │ reopen (bounded) or upstream change
                              └──────────── stale ◄────────┘
```

| Piece | File |
|---|---|
| Transition table and events | `ButlerCore/Goals/GoalStateMachine.swift`, `GoalInputs.swift` |
| Derived state and decisions | `GoalProgress.swift` |
| Plan personalisation | `GoalPlanner.swift` |
| Documents, impact, checks, export | `GoalDocument.swift`, `DocumentVersioning.swift`, `DocumentImpact.swift`, `DocumentChecks.swift`, `DocumentExport.swift` |
| Capabilities and adapters | `GoalCapabilities.swift`, `GoalAdapters.swift`; on-device model in `ButlerMacHost/Goals/OnDeviceGoalModel.swift` |
| Application service | `GoalCoordinator.swift` |
| Memory (consent-gated) | `GoalMemory.swift`; tables `goals`, `goal_documents`, `goal_episodes` in `EncryptedStore` |
| Draft quality | `DraftRubric.swift`, [eval report](../../mlOps/reports/guided-goals-draft-eval.md) |

## Commands

```sh
swift test --package-path core/macos --filter "Goal|Blueprint|Document|Capability|DraftRubric"
BUTLER_LIVE_MODEL=1 swift test --package-path core/macos --filter LiveModelEvalTests   # on-device model, opt-in
uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py --check
```

To author a blueprint, see [operations/goal-blueprints.md](operations/goal-blueprints.md). Release gates are listed in
[evaluation.md](evaluation.md#release-gates).
