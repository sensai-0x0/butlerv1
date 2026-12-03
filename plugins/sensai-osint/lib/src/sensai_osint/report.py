"""Case reports with provenance. `for_cloud=True` keeps only infrastructure and organisation data (person entities
become counts, purpose and evidence are left out) so the result may be analysed by a cloud model.
"""

from __future__ import annotations

from collections import Counter, defaultdict

from sensai_osint.models import PERSON_TYPES
from sensai_osint.store.repo import Store


def build(store: Store, case_id: str, for_cloud: bool = False) -> str:
    case = store.case(case_id)
    spec = case.spec
    entities = store.entities(case_id)
    by_key = {e.key: e for e in entities}
    lines = [f"# {spec.title}", "",
             f"- Case: `{case_id}` ({case.status.value}), subject: {spec.subject_kind.value},"
             f" basis: {spec.basis.value}",
             f"- Opened: {case.opened_at:%Y-%m-%d %H:%M} UTC, confirmed by: {case.authentication}"]
    if not for_cloud:
        lines.append(f"- Purpose: {spec.purpose}")
    hidden = Counter(e.ref.type.value for e in entities if for_cloud and e.ref.type in PERSON_TYPES)
    if hidden:
        lines.append("- Withheld for cloud analysis: " + ", ".join(f"{n} {t}" for t, n in sorted(hidden.items())))
    lines += ["", "## Entities", ""]
    grouped: dict[str, list] = defaultdict(list)
    for entity in entities:
        if not (for_cloud and entity.ref.type in PERSON_TYPES):
            grouped[entity.ref.type.value].append(entity)
    for kind in sorted(grouped):
        lines.append(f"### {kind} ({len(grouped[kind])})")
        for entity in grouped[kind][:200]:
            observed = store.observations(entity.key)
            tools = sorted({o["tool"] for o in observed})
            marker = " · subject" if entity.is_subject else ""
            lines.append(f"- `{entity.ref.value}` — depth {entity.depth}{marker}"
                         + (f" — seen by {', '.join(tools)}" if tools else ""))
        lines.append("")
    lines += ["## Relationships", ""]
    relations = Counter()
    for source, target, relation, _ in store.edges(case_id):
        if for_cloud and (by_key[source].ref.type in PERSON_TYPES or by_key[target].ref.type in PERSON_TYPES):
            continue
        relations[relation] += 1
        if relations[relation] <= 25:
            lines.append(f"- {by_key[source].ref.value} —{relation}→ {by_key[target].ref.value}")
    lines += ["", "## Steps", "", "| Tool | Version | Outcome | Findings | New | Dropped | Held |",
              "|---|---|---|---|---|---|---|"]
    for run in store.runs(case_id):
        lines.append(f"| {run['tool']} | {run['tool_version'] or ''} | {run['outcome']} | {run['findings']} |"
                     f" {run['new_entities']} | {run['dropped']} | {run['quarantined']} |")
    pending = store.pauses(case_id)
    lines += ["", "## Waiting for your decision", ""]
    lines += [f"- `{p['pause_id']}` {p['tool']}: {'; '.join(p['reasons'])}" for p in pending] or ["- Nothing pending."]
    held = store.quarantined(case_id)
    lines += ["", f"Held back for review: {len(held)} findings (`sensai-osint quarantine {case_id}`)."]
    return "\n".join(lines) + "\n"
