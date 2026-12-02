# Authoring a goal blueprint

Use this when adding a Guided Goals blueprint or changing one. Blueprints are data (ADR-0008): YAML sources in
`shared/blueprints/<category>/<id>.yaml`, built into JSON that ships with Butler for Mac.

## Steps

1. Copy the closest existing blueprint. The file name must equal its `id`.
2. Bump `version` (semver) for any change to a shipped blueprint. Goals keep the version they started from.
3. Use camelCase keys. Quote any text value containing `,`, `:`, `?` or `#` inside `{ … }` flow maps.
4. Ask for a `capability`, never an agent: `userInput`, `questionnaire`, `templateFill`, `checklist`,
   `draftSection`, `summariseSources`, `reconcileDocuments`.
5. Mark stages that touch tax, legal structure, insurance or financial forecasts with `professionalReview`.
6. Link only to official resources over `https://` with no query string. Butler shows links; it never fetches them.
7. Build and check:

```sh
uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py          # write JSON
uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py --check  # CI: stale or invalid fails
uv run --with pyyaml --with jsonschema --with pytest pytest -q shared/blueprints/tests
swift test --package-path core/macos --filter "BundledBlueprintTests|BlueprintGoldenTests"
```

## What the checks enforce

- The JSON Schema (`shared/schemas/GoalBlueprint.schema.json`): closed keys, enums, lengths, identifiers.
- The rules in `blueprint_rules.py`, which Swift `GoalBlueprintValidator` mirrors. Stages must be acyclic, and
  every `document:` input must be produced by an upstream stage. Each document needs exactly one producer.
  A `when` condition must read a choice question and use its choices.
- The golden runs drive every bundled blueprint to completion. Then they change an early answer and expect the
  documents downstream to be flagged.

## Done when

`--check` passes, the golden runs pass, and `run_gate.py` shows `[PASS] goal-blueprints`.
