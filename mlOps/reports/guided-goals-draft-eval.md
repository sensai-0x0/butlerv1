# Guided Goals: on-device draft eval

Offline quality check for drafts made by `ModelDraftAdapter` on Apple's on-device model
(ADR-0009, guided-goals G8.3). Scored by `DraftRubric` (`core/macos/Sources/ButlerCore/Goals/DraftRubric.swift`):

| Criterion | Meaning |
|---|---|
| completeness | Share of the document's sections with real text: at least 4 words beyond an echoed heading, and not ending on a dangling colon |
| provenance | Share of sections tagged as drafts (`modelEstimate`/`recommendation`), never as the user's |
| grounded | Share of figures (2+ digits) in the draft that appear in the task's inputs |

Pass mark: overall ≥ 0.90. Regression: a drop of more than 0.05 against the previous run.

## How to run

```sh
cd core/macos
BUTLER_LIVE_MODEL=1 swift test --filter LiveModelEvalTests   # skipped unless set; needs macOS 26 and the model
```

The case drafts the Business concept brief (3 sections) for a synthetic consultancy, using four
answers (idea, region, budget 15000, side venture). The model is nondeterministic, so sample several runs.

## Results, 2026-12-02 (macOS 26.3, on-device SystemLanguageModel)

| Prompt | Runs | Passed | Runs with invented figures | Mean overall |
|---|---|---|---|---|
| v1: "Do not invent figures, names or sources." | 7 | 3 | 5 (e.g. "fewer than 10 employees", 200000, 5000) | 0.88 |
| v2: adds "Never write a number, price, date, percentage or count unless it appears in the facts; write 'To confirm:' instead." | 6 | 5 | 0 | 0.98 |

v1 counts two exploratory runs (scored before the heading-echo rule existed) plus five sampled runs.
The one v2 failure was an incomplete section, not an invented figure.
The exploratory runs also showed one section that only echoed its heading ("Constraints"). That led to the
heading-echo cleanup in `GoalPrompts.clean` and the substantive-section rule in the rubric.

## What the product does about the remaining risk

- Every model section is stored as `modelEstimate`, and a stage can't be approved until the user confirms or edits each section.
- After each draft, `GoalCoordinator.figureWarnings` names any figure that isn't in the user's inputs ("Check these figures…").
- With no model available, every task falls back to the user writing the section.
