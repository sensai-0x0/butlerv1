# Evaluation

How we know Butler works, and how much each kind of evidence is worth. A green test proves a behaviour on the inputs it uses; a model metric proves accuracy on the data it was scored on. Neither proves a user will find a suggestion helpful. Only the pilot can.

## Evidence ladder

| Level | What it shows | Where |
|---|---|---|
| 1. Contract conformance | Chrome and the Mac agree on every message | Shared fixtures in `shared/bridge/fixtures/`, run by Zod, Swift and `validate_fixtures.py` (JSON Schema) |
| 2. Unit and property tests | Pure logic is correct, bounded and deterministic | Vitest, Swift Testing, pytest |
| 3. Parity | The shipped model runtime equals the trainer | `workflow-recognizer.fixture.json` |
| 4. Offline model metrics | Accuracy on held-out synthetic data | `mlOps/reports/REPORT.md` |
| 5. UI behaviour | Keyboard flows, states, both colour schemes | Playwright on the real extension; panel snapshots on the Mac |
| 6. Release gates | The architecture guide's acceptance checklist | Manual plus automated, before a pilot |
| 7. Pilot outcomes | People accept suggestions and keep Butler on | 5–10 user pilot (M6) |

Levels 1–5 run on every change. Nothing below level 7 is evidence that Butler is useful.

## Test inventory

| Suite | Count | Covers | Run |
|---|---|---|---|
| Chrome unit | 226 in 19 files | Contracts for every shared schema, bridge client (offline reasons, generation gating, version negotiation), candidate offers, anonymisation, presence reducer, runs, recognizer parity, settings and consent, sync and outbox, interaction state, labels | `bun run test:unit` |
| Chrome e2e | 7 | Pinned extension ID, onboarding, listening, building by keyboard, ⌘K actions, pause; light and dark | `bun run test:e2e` |
| Chrome a11y, smoke | 0 | Projects exist (axe-core, smoke) but have no tests yet | `bun run test:a11y`, `test:smoke` |
| Swift | 226 in 51 suites (94 added with Guided Goals and the Studio split) | Controller, tool gate, store and rollback, bridge contract fixtures, push, activity sync, consent purge, native messaging installer, interaction and assist, panel, routines | `swift test` |
| Python | 9 | Featurisation parity with TypeScript, split determinism and leakage, Markov backoff, export reproduces sklearn, loader validation, ground-truth audit | `uv run pytest -q` |
| Guards | 3 | MV3 permissions and keystroke rules, macOS forbidden APIs, canonical contracts | `operations/verify.md` |

## Models

Trained by `uv run python -m butler_ml.train` on `developer-intelligence-v1-medium`. Numbers from `mlOps/reports/metrics.json`.

| Model | Held-out | Result | Shipped |
|---|---|---|---|
| Workflow recognizer, browser sites | 378 runs, including partial runs and 300 "other" windows | 95.5% accuracy, 91.8% macro F1. Gated at 0.85: 85.7% precision, 61.5% of real workflow runs named. By run length: 2 sites 87.7%, 3 93.1%, 4+ ≈ 97%. | Chrome |
| Workflow recognizer, all tools and operations | 159 runs | 100% | Artifact only |
| Next step | 196 predictions | 96.4% top-1, 100% top-3 | Artifact only |

### How the numbers are produced

- **Split.** Executions are split 70/15/15 per workflow by a hash of their id, and every prefix of an execution stays in its execution's split, so no run leaks across splits. "Other" windows are split by session.
- **Tuning.** Smoothing is chosen by validation macro F1. The display threshold is the lowest that reaches 90% precision on validation. It reached 85.7% on test, below target, which is reported rather than retuned on test.
- **Parity.** 40 held-out cases with Python's class and confidence are bundled; the TypeScript runtime must match to four decimal places.
- **Determinism.** The same dataset produces byte-identical artifacts and report.

### Data audit (run with every training)

| Check | Result | Meaning |
|---|---|---|
| Activity type from events | 19.8% vs 20.0% majority, p = 0.59 | No signal. Don't train on events for activity. |
| Next tool from previous tool | 9.7% vs 10% chance | No signal. |
| Ground-truth label consistency | 2 of 300 references match | Labels unusable for evaluation. |

### Known limits

- Every execution of a workflow follows the same template, so the full recognizer and next-step model are near-perfect by construction. They prove the pipeline, not real accuracy.
- "Pull request review" happens on GitHub alone, so the browser model cannot see it. It needs page-area features (pull, files, issue), which the extension already computes.
- "Other" is drawn from a random event stream. Real browsing is less random, so real false-positive rates will differ.

### Before a model ships

1. Audit passes, or its failures are explained in the report.
2. Gated precision on test is reported next to the target.
3. A parity fixture is regenerated and the TypeScript test passes.
4. The report's caveats are true for this dataset.

## Release gates

The architecture guide's acceptance table, adapted to what exists:

| Gate | Check | State |
|---|---|---|
| Trigger and relevance | One cue at a time; nothing on the keystroke path; names only above threshold | Automated (unit, guard) |
| Keyboard flow | ⌘K, arrows, Return, Escape peel back one layer; Escape never dismisses a suggestion | Automated (e2e) for Chrome; manual for Mac |
| Races and boundaries | Generations, revisions, idempotent writes, outbox resend | Automated (unit) |
| Learning and privacy | Off by default; revocation purges both sides; closed payloads; no URLs in sync | Automated (unit, conformance, consent purge) |
| Host and accessibility | VoiceOver on the Mac panel, screen reader and axe on the popup, 24×24 targets, reduced motion | **Manual, not yet done** |
| Cross-process bridge | A real Chrome talking to a real `Butler.app` | **Not yet automated** |
| Guided Goals: user authority | No stage reaches approved without a user action; drafts can't claim user provenance; stale results never advance state | Automated (table, property over 60 random blueprints, coordinator race) |
| Guided Goals: writes | Only `goals.export_document`; preview first, authorized folder, never overwrites | Automated (exporter, isolation scan) |
| Guided Goals: model off | Every blueprint completes by hand with no model | Automated (view model, golden runs) |
| Guided Goals: draft quality | On-device drafts complete, tagged as drafts, no invented figures | Opt-in live eval: 5/6 pass, 0/6 invented figures ([report](../../mlOps/reports/guided-goals-draft-eval.md)) |
| Guided Goals: keyboard and VoiceOver | One full goal by keyboard and VoiceOver in the real window | **Manual, not yet done** |
