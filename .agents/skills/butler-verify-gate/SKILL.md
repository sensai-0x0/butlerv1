---
name: butler-verify-gate
description: >-
  Orchestrate end-to-end project verification across contracts, tool registry,
  macOS host, Chrome MV3 extension, butler-bridge, and AGENTS.md PROGRESS.md
  logging hygiene. Use before completing milestones, committing changes, or
  running pre-pilot verification gates.
---

# Butler Verify Gate (Master Orchestrator)

Composes all Butler skills and repository governance checks into one deterministic verification pipeline.

## Composed Skills
1. `butler-contracts` (`check_contracts.py`)
2. `butler-tool-registry` (`validate_registry.py` -> calls `butler-contracts`)
3. `butler-macos-dev` (`verify_macos.py` -> calls `macos-guard`, `butler-contracts`, `butler-bridge-dev`)
4. `butler-chrome-dev` (`verify_chrome.py` -> calls `chrome-guard`, `butler-contracts`, `butler-bridge-dev`)
5. `butler-bridge-dev` (`bridge_doctor.py` -> calls `butler-contracts`)
6. `AGENTS.md` governance check (`plans/PROGRESS.md` ISO-8601 timestamp format & required planning docs).

## Steps
1. Run the composed gate pipeline:
   ```bash
   python3 .agents/skills/butler-verify-gate/scripts/run_gate.py
   ```
2. Run with test execution (`--run-tests`) once `macos/` or `chrome/` codebases exist:
   ```bash
   python3 .agents/skills/butler-verify-gate/scripts/run_gate.py --run-tests
   ```
3. Inspect structured JSON report (`--json`) for automated CI or milestone review.
4. Before finalizing any milestone task, ensure [plans/PROGRESS.md](../../../plans/PROGRESS.md) has a new timestamped bullet and [plans/MILESTONES.md](../../../plans/MILESTONES.md) / [plans/ROADMAP.md](../../../plans/ROADMAP.md) checkboxes reflect verified completions.

## Validation
- Exit code `0` confirms every composed skill and governance check succeeded with zero errors.
