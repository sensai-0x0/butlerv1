"""The repository review (S8, P4.4): deterministic architecture checks that write proposals, never code.

Run on pushes to `main` (opt-in pre-push hook, always lets the push through) and in a read-only CI job that keeps
the report as an artifact. Every finding is phrased as a repository proposal for a person: the Supervisor has no
write path to the repository and promotes nothing from here.
"""

from __future__ import annotations

import json
import re
import subprocess
from dataclasses import asdict, dataclass
from pathlib import Path

PROMPTS = "core/intelligence/src/butler_runtime/prompts"
ADR_DIR = "docs/engineering-intelligence/adr"
RUNTIME_EVALS = "core/intelligence/src/butler_runtime/evals.py"
_PROMPT = re.compile(rf"^{re.escape(PROMPTS)}/(?P<family>[a-z]+)-v(?P<version>\d+)\.md$")
_SCHEMA = re.compile(r"^shared/(schemas|bridge/payloads)/.+\.schema\.json$")
_FIXTURE = re.compile(r"^shared/(schemas/fixtures|bridge/fixtures)/")
_ADR_REF = re.compile(r"\bADR-(\d{4})\b")
_ADR_FILE = re.compile(r"^(\d{4})-.+\.md$")
SCANNED_SUFFIXES = (".md", ".py", ".swift", ".ts", ".tsx")


@dataclass(frozen=True)
class Finding:
    check: str
    severity: str  # info | warning | problem
    path: str
    proposal: str


def _git(root: Path, *args: str) -> str:
    result = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True, check=False, timeout=60)
    return result.stdout if result.returncode == 0 else ""


def changed_files(root: Path, base: str | None) -> list[tuple[str, str]]:
    """(status, path) for files changed between `base` and HEAD; nothing when there is no base."""
    if not base:
        return []
    out = _git(root, "diff", "--name-status", "--no-renames", f"{base}...HEAD")
    pairs = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) == 2:
            pairs.append((parts[0][:1], parts[1]))
    return pairs


def prompts_edited_in_place(changes: list[tuple[str, str]]) -> list[Finding]:
    out = []
    for status, path in changes:
        match = _PROMPT.match(path)
        if match and status == "M":
            family, version = match["family"], int(match["version"])
            out.append(Finding("prompt_edited_in_place", "problem", path,
                               f"Keep {family}-v{version} as shipped and add {family}-v{version + 1}.md instead, so "
                               "traces, bundles and experiments can tell the two prompts apart."))
    return out


def schemas_without_fixtures(changes: list[tuple[str, str]]) -> list[Finding]:
    schemas = [p for s, p in changes if s in {"A", "M"} and _SCHEMA.match(p)]
    if not schemas or any(_FIXTURE.match(p) for _, p in changes):
        return []
    return [Finding("schema_without_fixtures", "warning", p,
                    "Add or update a valid and an invalid fixture for this schema change.") for p in schemas]


def tracked_files(root: Path) -> list[str]:
    """Source and docs; tests are skipped, since they may cite made-up ADRs as data."""
    return [p for p in _git(root, "ls-files").splitlines()
            if p.endswith(SCANNED_SUFFIXES) and "/tests/" not in f"/{p}"]


def adr_drift(root: Path, files: list[str]) -> list[Finding]:
    adr_dir = root / ADR_DIR
    if not adr_dir.is_dir():
        return []
    existing = {m[1] for f in adr_dir.iterdir() if (m := _ADR_FILE.match(f.name))}
    out, seen = [], set()
    for path in files:
        try:
            text = (root / path).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        for number in set(_ADR_REF.findall(text)) - existing:
            if (number, path) not in seen:
                seen.add((number, path))
                out.append(Finding("adr_missing", "warning", path,
                                   f"ADR-{number} is referenced but has no file in {ADR_DIR}; write it or fix the "
                                   "reference."))
    index = adr_dir / "README.md"
    if index.is_file():
        listed = index.read_text(encoding="utf-8")
        for number in sorted(existing):
            if number not in listed:
                out.append(Finding("adr_unindexed", "info", f"{ADR_DIR}/README.md",
                                   f"List ADR-{number} in the ADR index."))
    return out


def prompt_families_without_evals(root: Path) -> list[Finding]:
    prompts = root / PROMPTS
    evals = root / RUNTIME_EVALS
    if not prompts.is_dir():
        return []
    families = sorted({m["family"] for f in prompts.iterdir()
                       if (m := _PROMPT.match(f"{PROMPTS}/{f.name}"))})
    covered = evals.read_text(encoding="utf-8") if evals.is_file() else ""
    return [Finding("prompt_family_without_eval", "info", f"{PROMPTS}/{family}-v*.md",
                    f"Add a runtime eval case for the {family} prompt family before its next version.")
            for family in families if f'"{family}.' not in covered]


def contract_and_dataset_drift(root: Path) -> list[Finding]:
    from butler_supervisor import schema_export
    from butler_supervisor.evaluation import datasets

    schemas = root / "shared" / "schemas" / "supervisor"
    out = [Finding("contract_drift", "problem", f"shared/schemas/supervisor/{name}",
                   "The committed schema no longer matches the Supervisor's models; regenerate it with "
                   "`butler-supervisor-schemas --write` in the same change.")
           for name in (schema_export.stale(schemas) if schemas.is_dir() else [])]
    return out + [Finding("protected_dataset_drift", "problem", "core/intelligence/supervisor", issue)
                  for issue in datasets.problems()]


def eval_regressions() -> list[Finding]:
    from butler_supervisor.evaluation import reflection_eval

    report = reflection_eval.run()
    if report["passed"]:
        return []
    failing = ", ".join(f"{k} {v:.2f}" for k, v in report["scores"].items() if v < report["threshold"])
    return [Finding("eval_regression", "problem", "core/intelligence/supervisor/src/butler_supervisor/evaluation",
                    f"supervisor_reflection is below its threshold ({failing}); fix it before merging.")]


def review(root: Path, base: str | None, *, run_evals: bool = True) -> list[Finding]:
    changes = changed_files(root, base)
    findings = [*prompts_edited_in_place(changes), *schemas_without_fixtures(changes),
                *adr_drift(root, tracked_files(root)), *prompt_families_without_evals(root),
                *contract_and_dataset_drift(root)]
    if run_evals:
        findings += eval_regressions()
    order = {"problem": 0, "warning": 1, "info": 2}
    return sorted(findings, key=lambda f: (order[f.severity], f.check, f.path))


def render_markdown(findings: list[Finding], base: str | None) -> str:
    lines = ["# Supervisor repository review", "",
             f"Compared with `{base}`." if base else "No base given: whole-repository checks only.", "",
             "Each item is a proposal for a person. Nothing here changes the repository.", ""]
    if not findings:
        lines.append("No findings.")
    for f in findings:
        lines.append(f"- **{f.severity}** `{f.check}` · `{f.path}`: {f.proposal}")
    return "\n".join(lines) + "\n"


def write_report(findings: list[Finding], base: str | None, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    payload = {"base": base, "findings": [asdict(f) for f in findings],
               "counts": {s: sum(f.severity == s for f in findings) for s in ("problem", "warning", "info")}}
    (out / "review.json").write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    (out / "review.md").write_text(render_markdown(findings, base), encoding="utf-8")
