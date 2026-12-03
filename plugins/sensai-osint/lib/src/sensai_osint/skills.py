"""The seven skills as the engine sees them: which tools each may use and which case subjects it serves.

The Claude Code skills (plugin `skills/*/SKILL.md`) and Butler's in-app AI both call the engine with these names.
"""

from __future__ import annotations

from dataclasses import dataclass

from sensai_osint.models import SubjectKind

ALL_SUBJECTS = frozenset(SubjectKind)


@dataclass(frozen=True)
class Skill:
    name: str
    tools: frozenset[str]
    subjects: frozenset[SubjectKind]
    summary: str


SKILLS: dict[str, Skill] = {s.name: s for s in [
    Skill("osint-infrastructure",
          frozenset({"dig", "whois", "crtsh", "subfinder", "amass", "dnstwist", "shodan", "nmap"}),
          frozenset({SubjectKind.INFRASTRUCTURE, SubjectKind.ORGANISATION}),
          "Domains, IPs and certificates → DNS, registration, subdomains, lookalikes, exposed services"),
    Skill("osint-organisation",
          frozenset({"whois", "crtsh", "dig", "theharvester", "exiftool"}),
          frozenset({SubjectKind.ORGANISATION}),
          "Organisations → domains, email patterns, public documents and their metadata"),
    Skill("osint-person",
          frozenset({"maigret", "sherlock", "holehe", "phoneinfoga"}),
          frozenset({SubjectKind.PUBLIC_FIGURE, SubjectKind.PRIVATE_PERSON, SubjectKind.SELF}),
          "Named people → account presence and contact metadata, within the case's basis and limits"),
]}

# osint-pivot draws on every tool the case's subject allows; osint-case, osint-report and osint-tooling manage
# the case, its report and the tools rather than running tools themselves.
MANAGEMENT_SKILLS = ("osint-case", "osint-pivot", "osint-report", "osint-tooling")


def tools_for(skill_name: str | None, subject: SubjectKind) -> frozenset[str]:
    """Tools a skill may use in a case with this subject.

    The pivot (None or "osint-pivot") may use every tool: crossing from an organisation onto a person must reach
    the ethics policy, which pauses it for the person's decision, rather than being silently impossible.
    """
    if skill_name is None or skill_name == "osint-pivot":
        return frozenset().union(*(s.tools for s in SKILLS.values()))
    skill = SKILLS.get(skill_name)
    if skill is None:
        raise KeyError(f"unknown skill {skill_name!r}; expected one of {sorted(SKILLS)} or osint-pivot")
    if subject not in skill.subjects:
        raise PermissionError(f"{skill_name} does not serve {subject.value} cases")
    return skill.tools
