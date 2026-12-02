#!/usr/bin/env python3
"""Validate Goal Blueprint YAML sources and emit the canonical JSON bundled with Butler for Mac.

    uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py
    uv run --with pyyaml --with jsonschema python3 shared/blueprints/build_blueprints.py --check

Sources: shared/blueprints/<category>/<id>.yaml (one blueprint per file; the file stem must equal the id).
Output:  core/macos/Sources/ButlerMacHost/Resources/Blueprints/<id>.json (generated; never edit).
`--check` writes nothing and exits 1 when any source is invalid or any output is missing or stale.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[1]
SCHEMA_PATH = REPO / "shared/schemas/GoalBlueprint.schema.json"
OUTPUT_DIR = REPO / "core/macos/Sources/ButlerMacHost/Resources/Blueprints"

sys.path.insert(0, str(HERE))
from blueprint_rules import semantic_errors  # noqa: E402


def load_validator():
    from jsonschema import Draft202012Validator

    return Draft202012Validator(json.loads(SCHEMA_PATH.read_text(encoding="utf-8")))


def validate(blueprint: object, validator) -> list[str]:
    """Schema errors first; semantic rules only run on a schema-valid blueprint."""
    schema_errors = [
        f"{'/'.join(str(p) for p in e.absolute_path) or '<root>'}: {e.message}"
        for e in sorted(validator.iter_errors(blueprint), key=lambda e: list(e.absolute_path))
    ]
    if schema_errors:
        return schema_errors
    return semantic_errors(blueprint)  # type: ignore[arg-type]


def canonical_json(blueprint: dict) -> str:
    return json.dumps(blueprint, indent=2, ensure_ascii=False, sort_keys=False) + "\n"


def source_files(source_dir: pathlib.Path) -> list[pathlib.Path]:
    return sorted(p for p in source_dir.rglob("*.yaml") if p.is_file())


def build(source_dir: pathlib.Path, output_dir: pathlib.Path, check: bool) -> list[str]:
    """Returns problems; empty means success. Writes outputs only when not checking."""
    import yaml

    validator = load_validator()
    problems: list[str] = []
    expected: dict[str, str] = {}
    for path in source_files(source_dir):
        rel = path.relative_to(source_dir)
        try:
            data = yaml.safe_load(path.read_text(encoding="utf-8"))
        except yaml.YAMLError as exc:
            problems.append(f"{rel}: not valid YAML ({exc.__class__.__name__})")
            continue
        errors = validate(data, validator)
        if not errors and data["id"] != path.stem:
            errors = [f"file name must match id '{data['id']}'"]
        if not errors and f"{data['id']}.json" in expected:
            errors = [f"blueprint id '{data['id']}' is defined more than once"]
        problems += [f"{rel}: {e}" for e in errors]
        if not errors:
            expected[f"{data['id']}.json"] = canonical_json(data)

    existing = {p.name for p in output_dir.glob("*.json")} if output_dir.exists() else set()
    if check:
        for name, text in expected.items():
            target = output_dir / name
            if not target.exists() or target.read_text(encoding="utf-8") != text:
                problems.append(f"{name}: generated output is missing or stale; run build_blueprints.py")
        problems += [f"{name}: output has no source blueprint" for name in sorted(existing - expected.keys())]
        return problems

    if problems:
        return problems
    output_dir.mkdir(parents=True, exist_ok=True)
    for name, text in expected.items():
        (output_dir / name).write_text(text, encoding="utf-8")
    for name in existing - expected.keys():
        (output_dir / name).unlink()
    return []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="validate and compare without writing")
    parser.add_argument("--source", type=pathlib.Path, default=HERE)
    parser.add_argument("--output", type=pathlib.Path, default=OUTPUT_DIR)
    args = parser.parse_args(argv)
    problems = build(args.source, args.output, args.check)
    for problem in problems:
        print(f"FAIL {problem}")
    if problems:
        return 1
    print("PASS: blueprints are valid" + (" and up to date" if args.check else " and written"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
