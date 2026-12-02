# ADR-0008: Guided Goals runs in Swift ButlerCore and blueprints are data

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

plans/butler-guided-goals.md proposes a Python core/goals/ engine. Butler.app owns planning, memory and consent (ADR-0006), and ButlerCore is platform-free Swift with injected clock and storage. Swift has no built-in YAML parser.

## Decision

The Guided Goals domain, planner, state machine and repository port live in Swift under core/macos/Sources/ButlerCore/Goals; host adapters live in ButlerMacHost/Goals. Blueprints are authored as YAML in shared/blueprints/, validated against shared/schemas/GoalBlueprint.schema.json by shared/blueprints/build_blueprints.py, and emitted as canonical JSON bundled with the Mac app. The build step has a --check mode, like build_tokens.py. The deterministic state machine, never a model, decides readiness, staleness and completion.

## Consequences

One planning brain stays in Butler.app. Blueprint changes need a rebuild of the JSON and the --check gate catches stale output. Swift re-validates bundled blueprints because bundled data is still untrusted. Python is limited to authoring and offline evals.

## Alternatives considered

Python engine in core/goals (splits planning ownership away from Butler.app and adds a runtime). JSON-only authoring (hard to review). A Swift YAML dependency (extra supply-chain surface for a build-time concern).
