#!/usr/bin/env python3
"""Memory integrity checks on the repository's ADR and rule files, for the verify gate (stdlib only).

Duplicate ADR numbers and references to ADRs that do not exist. The database-backed checks run with
`butler-intel check`. Prints {skill, ok, errors, warnings}; exits 1 when there are errors.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(REPO / "engineering-intelligence" / "src"))

from butler_intelligence.application.check_integrity import file_findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", default=str(REPO))
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    findings = file_findings(Path(args.repo_root).resolve())
    result = {
        "skill": "memory-integrity",
        "ok": not any(f.severity == "error" for f in findings),
        "errors": [f.message for f in findings if f.severity == "error"],
        "warnings": [f.message for f in findings if f.severity == "warning"],
    }
    if args.json:
        print(json.dumps(result))
    else:
        for line in result["errors"] + result["warnings"]:
            print(line)
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
