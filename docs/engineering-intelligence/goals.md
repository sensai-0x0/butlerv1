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
- The only effect outside Butler's store is an approved document export through `ToolRegistry` → `SafeValidator` → `ActionRunner`.

## Authoring a blueprint

```sh
python3 shared/blueprints/build_blueprints.py          # YAML → validated JSON
python3 shared/blueprints/build_blueprints.py --check  # CI: fails on invalid or stale output
```

Task list and status: `plans/guided-goals-tasks.md`.
