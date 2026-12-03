"""What a bundle change may touch, by approval class (AUTHORITY.md, policy.json `refusedChangeAreas`).

Checked on the documents, not on change paths, so replacing a whole object cannot smuggle a change past it:
- `bundle.low`: the retrieval plan, and supervision levels raised (never lowered: the Supervisor must not reduce
  the evidence it is judged on);
- `bundle.routing`: a profile's tier, and the tier table, using only models the runtime ships with;
- `bundle.prompt_select`: which shipped prompt version a family uses.
Never in a bundle: guardrails (fixed by policy at approval), the Supervisor's own `supervise.*` profiles, adding or
removing profiles, output-token limits, and any area `policy.json` refuses. Swift runs the same check before it
signs (`SupervisorCandidateCheck.scopeProblem`); the runtime refuses unshipped models and changed `supervise.*`
profiles on load.
"""

from __future__ import annotations

from collections.abc import Iterable
from typing import Any

from butler_runtime.runtime.behaviour import SUPERVISOR_PROFILE_PREFIX, shipped_models

from butler_supervisor.domain.bundles import BehaviourBundle

# The bundle area each class may change. `profiles.tier` means only the tier of an existing profile.
CLASS_AREAS: dict[str, frozenset[str]] = {
    "bundle.low": frozenset({"retrieval_plan", "supervision_defaults"}),
    "bundle.routing": frozenset({"profiles.tier", "tiers"}),
    "bundle.prompt_select": frozenset({"prompt_versions"}),
}
# policy.json refused areas that have a home in a bundle document; the rest (privacy, consent, ...) have none,
# and the strict bundle schema refuses any key it does not know.
REFUSED_AREA_KEYS = {"guardrails": "guardrails"}
LEVEL_ORDER = {"none": 0, "reflect": 1, "card": 2}


def _changed_areas(before: dict[str, Any], after: dict[str, Any]) -> tuple[set[str], str | None]:
    areas: set[str] = set()
    for key in sorted(set(before) | set(after)):
        if key == "parent_version" or before.get(key) == after.get(key):
            continue
        if key != "profiles":
            areas.add(key)
            continue
        old, new = before.get("profiles", {}), after.get("profiles", {})
        if set(old) != set(new):
            return areas, "a bundle change cannot add or remove profiles"
        for name in sorted(old):
            if old[name] == new[name]:
                continue
            if name.startswith(SUPERVISOR_PROFILE_PREFIX):
                return areas, "the Supervisor's own profiles are not part of a change"
            if old[name].get("max_output_tokens") != new[name].get("max_output_tokens"):
                return areas, "output-token limits are not part of a change"
            areas.add("profiles.tier")
    return areas, None


def _lowers_supervision(before: dict[str, Any], after: dict[str, Any]) -> bool:
    old, new = before.get("supervision_defaults", {}), after.get("supervision_defaults", {})
    if set(old) - set(new):
        return True
    return any(LEVEL_ORDER[new[k]] < LEVEL_ORDER[old[k]] for k in old)


def _unshipped(after: dict[str, Any]) -> bool:
    shipped = shipped_models()
    return any((c["provider"], c["model"]) not in shipped for choices in after["tiers"].values() for c in choices)


def scope_problem(approval_class: str, base: BehaviourBundle, candidate: BehaviourBundle,
                  refused_areas: Iterable[str] = ("guardrails",)) -> str | None:
    """None when `candidate` changes only what `approval_class` may change; otherwise the reason it may not."""
    allowed = CLASS_AREAS.get(approval_class)
    if allowed is None:
        return f"{approval_class} does not change a bundle"
    before = base.model_dump(mode="json", exclude_none=True)
    after = candidate.model_dump(mode="json", exclude_none=True)
    areas, problem = _changed_areas(before, after)
    if problem is not None:
        return problem
    for area in refused_areas:
        key = REFUSED_AREA_KEYS.get(area)
        if key is not None and key in areas:
            return f"{area} are never changed by a proposal"
    outside = sorted(areas - allowed)
    if outside:
        return f"{approval_class} cannot change {', '.join(outside)}"
    if "supervision_defaults" in areas and _lowers_supervision(before, after):
        return "a change may raise supervision, never lower it"
    if "tiers" in areas and _unshipped(after):
        return "only models Butler ships with can be chosen"
    return None
