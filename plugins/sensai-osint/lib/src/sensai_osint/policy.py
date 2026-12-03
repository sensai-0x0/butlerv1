"""The ethics policy: every planned step and every tool output passes through here.

Three outcomes for a step:
- ALLOW: runs.
- PAUSE: a grey area. The step waits for the person's decision (Touch ID + recorded reason). Examples: a pivot from
  an organisation or infrastructure case onto a person, a person who is not a named subject, an active probe (even
  in scope), a tool that can reveal a home address.
- DENY: a hard limit, never overridable: active probing outside the authorised scope, tools whose purpose is to
  reveal special-category data, minors or precise location, and anything that would contact the person.

Output screening drops hard-limit data before it is stored (only a count is kept) and quarantines grey data
(home addresses, personal contacts outside a person case) until the person decides.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from enum import StrEnum

from sensai_osint.cases import CaseSpec
from sensai_osint.models import (
    PERSON_SUBJECTS,
    PERSON_TYPES,
    Activity,
    DataCategory,
    EntityRef,
    Finding,
    SubjectKind,
)

HARD_CATEGORIES: frozenset[DataCategory] = frozenset(
    {DataCategory.SPECIAL_CATEGORY, DataCategory.MINOR, DataCategory.PRECISE_LOCATION})
GREY_CATEGORIES: frozenset[DataCategory] = frozenset({DataCategory.HOME_ADDRESS, DataCategory.PERSONAL_CONTACT})


class Verdict(StrEnum):
    ALLOW = "allow"
    PAUSE = "pause"
    DENY = "deny"


@dataclass(frozen=True)
class Decision:
    verdict: Verdict
    reasons: tuple[str, ...] = ()
    triggers: tuple[str, ...] = ()  # stable codes, used to match a recorded human decision


@dataclass(frozen=True)
class ToolProfile:
    """What the policy needs to know about a tool, independent of how it is run."""

    name: str
    activity: Activity
    reveals: frozenset[DataCategory]
    contacts_subject: bool = False


def evaluate(case: CaseSpec, tool: ToolProfile, entity: EntityRef, approved: frozenset[str] = frozenset()) -> Decision:
    """Decide one planned step. `approved` holds trigger codes the person already allowed for this step."""
    hard = _hard_limits(case, tool, entity)
    if hard:
        return Decision(Verdict.DENY, tuple(r for _, r in hard), tuple(c for c, _ in hard))
    grey = [(code, reason) for code, reason in _grey_areas(case, tool, entity) if code not in approved]
    if grey:
        return Decision(Verdict.PAUSE, tuple(r for _, r in grey), tuple(c for c, _ in grey))
    return Decision(Verdict.ALLOW)


def _hard_limits(case: CaseSpec, tool: ToolProfile, entity: EntityRef) -> list[tuple[str, str]]:
    found = []
    if tool.contacts_subject:
        found.append(("contacts_subject", f"{tool.name} would contact the person; Butler never does that"))
    if tool.reveals & HARD_CATEGORIES:
        names = ", ".join(sorted(c.value for c in tool.reveals & HARD_CATEGORIES))
        found.append(("hard_category_tool", f"{tool.name} exists to reveal {names}, which is never collected"))
    if tool.activity is Activity.ACTIVE and not case.scope.covers(entity):
        found.append(("active_out_of_scope", f"{entity.value} is not in the authorised scope for active probing"))
    if tool.activity is Activity.ACTIVE and case.is_person_case:
        found.append(("active_on_person_case", "active probing is never part of an investigation of a person"))
    return found


def _grey_areas(case: CaseSpec, tool: ToolProfile, entity: EntityRef) -> list[tuple[str, str]]:
    found = []
    subjects = {(s.type, s.value) for s in case.subjects}
    if tool.activity is Activity.ACTIVE:
        found.append((f"active_probe:{entity.value}", f"{tool.name} sends traffic to {entity.value} (in scope)"))
    if entity.type in PERSON_TYPES:
        if case.subject_kind not in PERSON_SUBJECTS:
            found.append((f"pivot_to_person:{entity.value}",
                          f"this {case.subject_kind.value} case would start researching a person ({entity.value})"))
        elif (entity.type, entity.value) not in subjects and case.subject_kind is not SubjectKind.SELF:
            found.append((f"other_person:{entity.value}",
                          f"{entity.value} is not a named subject of this case; it may be someone else"))
    if DataCategory.HOME_ADDRESS in tool.reveals:
        found.append(("home_address_tool", f"{tool.name} can reveal home addresses"))
    return found


# --- output screening ----------------------------------------------------------------------------------------

_SPECIAL = re.compile(
    r"\b(diagnos\w*|hiv|cancer|pregnan\w*|disabilit\w*|mental health|therapy|religio\w*|church|mosque|synagogue|"
    r"sexual orientation|gay|lesbian|bisexual|transgender|ethnicity|ethnic origin|trade union|political party|"
    r"biometric|fingerprint|criminal record)\b", re.I)
_MINOR = re.compile(r"\b(aged? (?:[0-9]|1[0-7])\b|minor|child|kid|school ?(?:boy|girl)|year [0-9] student)\b", re.I)
_COORDINATES = re.compile(r"-?\d{1,2}\.\d{4,},\s*-?\d{1,3}\.\d{4,}")
_STREET = re.compile(r"\b\d{1,5}\s+[A-Z][a-z]+(?:\s[A-Z][a-z]+)*\s+(?:Street|St|Road|Rd|Avenue|Ave|Lane|Ln|Drive|Dr|"
                     r"Court|Ct|Place|Pl|Terrace|Tce|Crescent|Cres|Way)\b")


def classify_text(text: str) -> frozenset[DataCategory]:
    found = set()
    if _SPECIAL.search(text):
        found.add(DataCategory.SPECIAL_CATEGORY)
    if _MINOR.search(text):
        found.add(DataCategory.MINOR)
    if _COORDINATES.search(text):
        found.add(DataCategory.PRECISE_LOCATION)
    if _STREET.search(text):
        found.add(DataCategory.HOME_ADDRESS)
    return frozenset(found)


def _strings(value: object) -> list[str]:
    if isinstance(value, str):
        return [value]
    if isinstance(value, dict):
        return [s for v in value.values() for s in _strings(v)]
    if isinstance(value, list | tuple):
        return [s for v in value for s in _strings(v)]
    return []


@dataclass(frozen=True)
class Screened:
    kept: tuple[Finding, ...]
    quarantined: tuple[tuple[Finding, str], ...] = ()
    dropped: int = 0
    drop_reasons: tuple[str, ...] = field(default_factory=tuple)


def screen(case: CaseSpec, findings: tuple[Finding, ...]) -> Screened:
    kept, quarantined, dropped, reasons = [], [], 0, []
    for finding in findings:
        categories = set(finding.categories)
        for text in _strings(finding.attributes):
            categories |= classify_text(text)
        if categories & HARD_CATEGORIES:
            dropped += 1
            reasons.extend(sorted(c.value for c in categories & HARD_CATEGORIES))
            continue
        grey = categories & GREY_CATEGORIES
        if grey and not (case.is_person_case and DataCategory.HOME_ADDRESS not in grey):
            quarantined.append((finding.model_copy(update={"categories": frozenset(categories)}),
                                ", ".join(sorted(c.value for c in grey))))
            continue
        kept.append(finding.model_copy(update={"categories": frozenset(categories)}))
    return Screened(tuple(kept), tuple(quarantined), dropped, tuple(dict.fromkeys(reasons)))
