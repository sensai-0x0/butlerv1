"""Organisation and person adapters: theHarvester, document metadata, account presence, phone metadata.

Person adapters only ever establish *presence* (an account exists on a site, a number's carrier and country);
they never fetch private content, never contact the person, and their output passes the ethics screen.
"""

from __future__ import annotations

import json
import re
from pathlib import Path

from sensai_osint.adapters.base import InstallRecipe, Invocation, ToolSpec, ref
from sensai_osint.models import Activity, DataCategory, EntityRef, EntityType, Finding, Link, ParseResult

D = EntityType.DOMAIN
PRESENCE = frozenset({DataCategory.ONLINE_PRESENCE})


def _site(url: str) -> str:
    match = re.match(r"https?://(?:www\.)?([^/]+)", url)
    return match.group(1).lower() if match else url[:80]


class TheHarvester:
    spec = ToolSpec("theharvester", "theHarvester", Activity.PASSIVE, frozenset({D}),
                    frozenset({EntityType.EMAIL, D, EntityType.IP}),
                    frozenset({DataCategory.PROFESSIONAL_CONTACT, DataCategory.ORGANISATION,
                               DataCategory.INFRASTRUCTURE}),
                    InstallRecipe("brew", "theharvester"), version_args=("-h",), timeout_s=600, priority=40,
                    read_files=("harvest.json",),
                    summary="Organisation email addresses and hosts from public search sources")
    SOURCES = "crtsh,duckduckgo,hackertarget,rapiddns,urlscan,otx,threatminer"

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["theHarvester", "-d", entity.value, "-b", self.SOURCES, "-l", "200", "-f", "harvest"],
                          read_files=("harvest.json",))

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        data = json.loads(files.get("harvest.json") or "{}")
        findings, links = [], []
        for email in sorted(set(data.get("emails", [])))[:500]:
            if target := ref(EntityType.EMAIL, email):
                own = target.value.endswith("@" + entity.value)
                category = DataCategory.PROFESSIONAL_CONTACT if own else DataCategory.PERSONAL_CONTACT
                findings.append(Finding(entity=target, attributes={"source": "theharvester"},
                                        categories=frozenset({category}), confidence=0.7))
                links.append(Link(source=target, target=entity, relation="address_at", confidence=0.7))
        for host in sorted(set(data.get("hosts", [])))[:1000]:
            name = host.split(":")[0].lower()
            if name.endswith("." + entity.value) and (target := ref(D, name)):
                links.append(Link(source=target, target=entity, relation="subdomain_of", confidence=0.7))
        return ParseResult(findings=tuple(findings), links=tuple(links))


class ExifTool:
    """Metadata of a public document (author, software, company). Downloads into the sandbox first."""

    spec = ToolSpec("exiftool", "exiftool", Activity.PASSIVE, frozenset({EntityType.DOCUMENT}),
                    frozenset({EntityType.PERSON, EntityType.ORGANISATION}),
                    frozenset({DataCategory.DOCUMENT_METADATA, DataCategory.PROFESSIONAL_CONTACT}),
                    InstallRecipe("brew", "exiftool"), version_args=("-ver",), timeout_s=60, priority=45,
                    summary="Author, company and software metadata from public documents")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        if not entity.value.startswith("https://"):
            raise ValueError("documents are fetched over HTTPS only")
        return Invocation(["exiftool", "-j", "-Author", "-Creator", "-Company", "-Producer", "-CreatorTool",
                           "-LastModifiedBy", "-CreateDate", "document"],
                          prepare_downloads={"document": entity.value})

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        meta = (json.loads(stdout or "[{}]") or [{}])[0]
        attributes = {k: str(v)[:200] for k, v in meta.items() if k != "SourceFile"}
        links = []
        for key in ("Author", "Creator", "LastModifiedBy"):
            name = str(meta.get(key, "")).strip()
            software = re.search(r"(microsoft|adobe|word|acrobat|libreoffice)", name, re.I)
            if name and not software and (target := ref(EntityType.PERSON, name)):
                links.append(Link(source=entity, target=target, relation="authored_by", confidence=0.6))
        company = str(meta.get("Company", "")).strip()
        if company and (target := ref(EntityType.ORGANISATION, company)):
            links.append(Link(source=entity, target=target, relation="produced_by", confidence=0.6))
        finding = Finding(entity=entity, attributes=attributes,
                          categories=frozenset({DataCategory.DOCUMENT_METADATA}), confidence=0.9)
        return ParseResult(findings=(finding,), links=tuple(links))


def _account(site: str, url: str, owner: EntityRef, source: str) -> tuple[Finding, Link] | None:
    account = ref(EntityType.ACCOUNT, f"{site}:{url}"[:500])
    if account is None:
        return None
    finding = Finding(entity=account, attributes={"site": site, "url": url, "source": source},
                      categories=PRESENCE, confidence=0.6)
    return finding, Link(source=owner, target=account, relation="has_account", confidence=0.6)


def _pairs(items: list[tuple[Finding, Link] | None]) -> ParseResult:
    kept = [i for i in items if i is not None][:500]
    return ParseResult(findings=tuple(f for f, _ in kept), links=tuple(link for _, link in kept))


class Maigret:
    spec = ToolSpec("maigret", "maigret", Activity.PASSIVE, frozenset({EntityType.USERNAME}),
                    frozenset({EntityType.ACCOUNT}), PRESENCE, InstallRecipe("pipx", "maigret"),
                    timeout_s=600, priority=50,
                    summary="Accounts that exist for a username across ~3000 sites (presence only)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        report = f"report_{entity.value}_simple.json"
        return Invocation(["maigret", entity.value, "--json", "simple", "--folderoutput", ".", "--no-progressbar",
                           "--no-color", "--timeout", "15", "--no-recursion"], read_files=(report,))

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        data = json.loads(next(iter(files.values()), "{}") or "{}")
        items = [_account(_site(str(info.get("url_user", ""))), str(info.get("url_user", "")), entity, "maigret")
                 for info in data.values()
                 if isinstance(info, dict) and info.get("status", {}).get("status") == "Claimed"]
        return _pairs(items)


class Sherlock:
    spec = ToolSpec("sherlock", "sherlock", Activity.PASSIVE, frozenset({EntityType.USERNAME}),
                    frozenset({EntityType.ACCOUNT}), PRESENCE, InstallRecipe("pipx", "sherlock-project"),
                    timeout_s=600, priority=55, summary="Second opinion on username presence (presence only)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["sherlock", entity.value, "--print-found", "--no-color", "--timeout", "15",
                           "--folderoutput", "."])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        items = [_account(_site(m.group(2)), m.group(2), entity, "sherlock")
                 for m in re.finditer(r"^\[\+\]\s*([^:]+):\s*(https?://\S+)", stdout, re.M)]
        return _pairs(items)


class Holehe:
    spec = ToolSpec("holehe", "holehe", Activity.PASSIVE, frozenset({EntityType.EMAIL}),
                    frozenset({EntityType.ACCOUNT}), PRESENCE, InstallRecipe("pipx", "holehe"),
                    timeout_s=300, priority=50,
                    summary="Sites where an email address is registered (checks registration only; no login)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["holehe", entity.value, "--only-used", "--no-color", "--no-clear"])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        items = [_account(m.group(1).lower(), f"https://{m.group(1).lower()}", entity, "holehe")
                 for m in re.finditer(r"^\[\+\]\s*([a-z0-9.-]+\.[a-z]{2,})", stdout, re.M | re.I)]
        return _pairs(items)


class PhoneInfoga:
    spec = ToolSpec("phoneinfoga", "phoneinfoga", Activity.PASSIVE, frozenset({EntityType.PHONE}),
                    frozenset(), frozenset({DataCategory.PERSONAL_CONTACT}), InstallRecipe("brew", "phoneinfoga"),
                    version_args=("version",), timeout_s=120, priority=50,
                    summary="Country, carrier and line type of a phone number (no location tracking)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["phoneinfoga", "scan", "-n", entity.value, "--disable", "googlesearch"])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        wanted = {"country": r"Country:\s*(\S.*)", "carrier": r"Carrier:\s*(\S.*)", "line_type": r"Line type:\s*(\S.*)",
                  "valid": r"Valid:\s*(\S+)"}
        attributes = {k: m.group(1).strip() for k, p in wanted.items() if (m := re.search(p, stdout, re.I))}
        finding = Finding(entity=entity, attributes=attributes,
                          categories=frozenset({DataCategory.PERSONAL_CONTACT}), confidence=0.7)
        return ParseResult(findings=(finding,))

