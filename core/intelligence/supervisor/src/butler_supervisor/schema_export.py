"""Export shared/schemas/supervisor/*.schema.json from the domain models (the models are the source of truth).

    butler-supervisor-schemas --check   # exit 1 if a committed schema differs from the models
    butler-supervisor-schemas --write   # regenerate
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

from pydantic import TypeAdapter
from pydantic.json_schema import models_json_schema

from butler_supervisor.api import protocol
from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.events import SupervisorEvent
from butler_supervisor.domain.governance import ApprovalDecision, AuditEvent, DeploymentRecord
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.primitives import EvidenceRef
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection

SCHEMA_DIR = Path(__file__).resolve().parents[5] / "shared" / "schemas" / "supervisor"
ID_BASE = "https://butler.metacogna.local/schemas/supervisor/"
DRAFT = "https://json-schema.org/draft/2020-12/schema"

DESCRIPTIONS: dict[str, str] = {
    "SupervisorEvent": "Shape-only observation of Butler's in-app AI (P2.1, P2.2); one payload type per event type.",
    "EvidenceRef": "Where support for a claim can be inspected (dossier section 12).",
    "Reflection": "Structured interpretation of a bounded experience, with epistemic labels on every claim (P3).",
    "Finding": "A diagnosed condition with evidence, confidence and inspected versions (P3.5).",
    "ImprovementProposal": "A candidate change: evidence, baseline, diff hash, evaluation and rollback plan (P5.2).",
    "ExperimentRun": "Baseline versus candidate result on a versioned fixture dataset with the fake provider (P6).",
    "ApprovalDecision": "A person's decision, signed by Butler.app after LocalAuthentication (ADR-0022).",
    "DeploymentRecord": "What Butler.app promoted or rolled back, and why (P7.5, P7.6).",
    "AuditEvent": "Append-only, hash-chained governance and security audit entry (P1.5).",
    "SupervisorMemoryRecord": "Butler's institutional memory about itself (ADR-0023), separate from product memory.",
    "BehaviourBundle": "The only in-app change surface: profiles, tiers, retrieval plan, prompt versions (ADR-0022).",
}

SINGLE: dict[str, Any] = {
    "SupervisorEvent": TypeAdapter(SupervisorEvent),
    "EvidenceRef": EvidenceRef,
    "Reflection": Reflection,
    "Finding": Finding,
    "ImprovementProposal": ImprovementProposal,
    "ExperimentRun": ExperimentRun,
    "ApprovalDecision": ApprovalDecision,
    "DeploymentRecord": DeploymentRecord,
    "AuditEvent": AuditEvent,
    "SupervisorMemoryRecord": SupervisorMemoryRecord,
    "BehaviourBundle": BehaviourBundle,
}


def _decorate(name: str, schema: dict[str, Any], description: str) -> dict[str, Any]:
    head = {"$schema": DRAFT, "$id": f"{ID_BASE}{name}.schema.json", "title": name, "description": description}
    return head | {k: v for k, v in schema.items() if k not in {"title", "description"}}


def _single(name: str, target: Any) -> dict[str, Any]:
    adapter = target if isinstance(target, TypeAdapter) else TypeAdapter(target)
    return _decorate(name, adapter.json_schema(mode="validation"), DESCRIPTIONS[name])


def _protocol() -> dict[str, Any]:
    models = [protocol.SupervisorEnvelope, protocol.ProtocolError]
    models += [m for pair in protocol.METHOD_MODELS.values() for m in pair if m is not None]
    unique = list(dict.fromkeys(models))
    _, defs = models_json_schema([(m, "validation") for m in unique], ref_template="#/$defs/{model}")
    body = {"$ref": "#/$defs/SupervisorEnvelope", "$defs": defs["$defs"]}
    methods = {name: {"params": p.__name__ if p else None, "result": r.__name__}
               for name, (p, r) in protocol.METHOD_MODELS.items()}
    body["x-methods"] = methods
    return _decorate("SupervisorProtocol", body,
                     "Stdio frames between Butler.app and the Supervisor; x-methods maps each method to its $defs.")


def export() -> dict[str, dict[str, Any]]:
    schemas = {name: _single(name, target) for name, target in SINGLE.items()}
    schemas["SupervisorProtocol"] = _protocol()
    return schemas


def render(schema: dict[str, Any]) -> str:
    return json.dumps(schema, indent=2, ensure_ascii=False, sort_keys=False) + "\n"


def stale(directory: Path = SCHEMA_DIR) -> list[str]:
    """Names whose committed schema differs from the models."""
    return [name for name, schema in export().items()
            if not (directory / f"{name}.schema.json").exists()
            or (directory / f"{name}.schema.json").read_text(encoding="utf-8") != render(schema)]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="butler-supervisor-schemas", description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--check", action="store_true")
    group.add_argument("--write", action="store_true")
    parser.add_argument("--dir", type=Path, default=SCHEMA_DIR)
    args = parser.parse_args(argv)
    if args.write:
        args.dir.mkdir(parents=True, exist_ok=True)
        for name, schema in export().items():
            (args.dir / f"{name}.schema.json").write_text(render(schema), encoding="utf-8")
        sys.stderr.write(f"wrote {len(SINGLE) + 1} schemas to {args.dir}\n")
        return 0
    differing = stale(args.dir)
    for name in differing:
        sys.stderr.write(f"STALE {name}.schema.json (run butler-supervisor-schemas --write)\n")
    return 1 if differing else 0


if __name__ == "__main__":
    sys.exit(main())
