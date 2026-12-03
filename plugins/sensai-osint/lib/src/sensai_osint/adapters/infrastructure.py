"""Infrastructure adapters: DNS, WHOIS, certificate transparency, subdomain discovery, lookalikes, Shodan, nmap."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import ClassVar
from xml.etree import ElementTree

import httpx

from sensai_osint.adapters.base import InstallRecipe, Invocation, ToolSpec, ref
from sensai_osint.models import Activity, DataCategory, EntityRef, EntityType, Finding, Link, ParseResult

INFRA = frozenset({DataCategory.INFRASTRUCTURE})
D, IP = EntityType.DOMAIN, EntityType.IP
ROLE_MAILBOXES = re.compile(r"^(abuse|admin|hostmaster|postmaster|noc|security|info|contact|support|domains?|dns|"
                            r"registrar|legal|privacy|whois)[^@]*@", re.I)


def _under(name: str, domain: str) -> bool:
    name = name.lower().rstrip(".")
    return name == domain or name.endswith("." + domain)


class Dig:
    spec = ToolSpec("dig", "dig", Activity.PASSIVE, frozenset({D}), frozenset({D, IP}), INFRA,
                    InstallRecipe("system"), version_args=("-v",), timeout_s=30, priority=10,
                    summary="DNS records: A, AAAA, MX, NS, TXT, CNAME")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        argv = ["dig", "+noall", "+answer", "+time=5", "+tries=2"]
        for rtype in ("A", "AAAA", "MX", "NS", "TXT", "CNAME"):
            argv += [entity.value, rtype]
        return Invocation(argv)

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        links, txt = [], []
        for line in stdout.splitlines():
            parts = line.split(None, 4)
            if len(parts) < 5:
                continue
            rtype, data = parts[3].upper(), parts[4].strip()
            target = None
            if rtype in {"A", "AAAA"}:
                target, relation = ref(IP, data), "resolves_to"
            elif rtype == "MX":
                target, relation = ref(D, data.split()[-1]), "mail_exchanger"
            elif rtype == "NS":
                target, relation = ref(D, data), "name_server"
            elif rtype == "CNAME":
                target, relation = ref(D, data), "alias_of"
            elif rtype == "TXT":
                txt.append(data.strip('"'))
            if target is not None:
                links.append(Link(source=entity, target=target, relation=relation, confidence=0.95))
        attributes = {"txt": txt[:20], "spf": next((t for t in txt if t.startswith("v=spf1")), None)}
        return ParseResult(findings=(Finding(entity=entity, attributes=attributes, categories=INFRA, confidence=0.95),),
                           links=tuple(links))


class Whois:
    spec = ToolSpec("whois", "whois", Activity.PASSIVE, frozenset({D, IP}),
                    frozenset({EntityType.ORGANISATION, EntityType.EMAIL, D}),
                    frozenset({DataCategory.ORGANISATION, DataCategory.PROFESSIONAL_CONTACT,
                               DataCategory.PERSONAL_CONTACT}),
                    InstallRecipe("system"), version_args=(), timeout_s=40, priority=20,
                    summary="Registration: registrar, dates, name servers, registrant organisation, contacts")

    FIELDS: ClassVar[dict[str, str]] = {
        "registrar": r"Registrar:\s*(.+)", "created": r"Creat(?:ion|ed) Date:\s*(.+)",
        "expires": r"(?:Registry Expiry|Expiration) Date:\s*(.+)",
        "org": r"(?:Registrant Organi[sz]ation|OrgName|org-name|descr):\s*(.+)",
        "netname": r"NetName:\s*(.+)", "cidr": r"CIDR:\s*(.+)", "country": r"(?:Registrant )?Country:\s*(.+)",
    }

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["whois", entity.value])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        attributes = {k: m.group(1).strip() for k, pattern in self.FIELDS.items()
                      if (m := re.search(pattern, stdout, re.I))}
        servers = sorted({s.lower().rstrip(".") for s in re.findall(r"Name Server:\s*(\S+)", stdout, re.I)})
        findings = [Finding(entity=entity, attributes=attributes | {"name_servers": servers},
                            categories=frozenset({DataCategory.ORGANISATION}), confidence=0.9)]
        links = [Link(source=entity, target=t, relation="name_server", confidence=0.9)
                 for s in servers if (t := ref(D, s))]
        org = attributes.get("org")
        masked = not org or "redacted" in org.lower() or "privacy" in org.lower()
        if not masked and (target := ref(EntityType.ORGANISATION, org)):
            links.append(Link(source=entity, target=target, relation="registered_to", confidence=0.7))
        for email in sorted(set(re.findall(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+", stdout))):
            target = ref(EntityType.EMAIL, email)
            if target is None or "redacted" in email or "privacy" in email:
                continue
            role = bool(ROLE_MAILBOXES.match(email)) or (entity.type is D and email.endswith("@" + entity.value))
            category = DataCategory.PROFESSIONAL_CONTACT if role else DataCategory.PERSONAL_CONTACT
            findings.append(Finding(entity=target, attributes={"source": "whois"}, categories=frozenset({category}),
                                    confidence=0.7))
            links.append(Link(source=entity, target=target, relation="contact", confidence=0.7))
        return ParseResult(findings=tuple(findings), links=tuple(links))


class CrtSh:
    """Certificate transparency (crt.sh), in-process over HTTPS."""

    spec = ToolSpec("crtsh", None, Activity.PASSIVE, frozenset({D}), frozenset({D, EntityType.CERTIFICATE}), INFRA,
                    InstallRecipe("http"), timeout_s=60, priority=15,
                    summary="Subdomains and certificates from certificate transparency logs")
    URL = "https://crt.sh/"

    def __init__(self, client: httpx.Client | None = None) -> None:
        self._client = client

    def fetch(self, entity: EntityRef, secret: str | None) -> ParseResult:
        client = self._client or httpx.Client(timeout=self.spec.timeout_s, follow_redirects=True,
                                              headers={"User-Agent": "sensai-osint/0.1"})
        response = client.get(self.URL, params={"q": f"%.{entity.value}", "output": "json"})
        response.raise_for_status()
        return self.parse(entity, response.text)

    def parse(self, entity: EntityRef, body: str) -> ParseResult:
        rows = json.loads(body or "[]")
        names: set[str] = set()
        findings, links = [], []
        for row in rows[:2000]:
            for name in str(row.get("name_value", "")).splitlines():
                name = name.strip().lower().lstrip("*.")
                if _under(name, entity.value) and name != entity.value:
                    names.add(name)
        for name in sorted(names)[:500]:
            if target := ref(D, name):
                links.append(Link(source=target, target=entity, relation="subdomain_of", confidence=0.85))
        issuers = sorted({str(r.get("issuer_name", ""))[:200] for r in rows[:2000] if r.get("issuer_name")})
        findings.append(Finding(entity=entity, attributes={"certificates": len(rows), "issuers": issuers[:20]},
                                categories=INFRA, confidence=0.9))
        return ParseResult(findings=tuple(findings), links=tuple(links))


class Shodan:
    """Shodan host lookup over the REST API with the key from the Keychain (never the CLI's plaintext key file)."""

    spec = ToolSpec("shodan", None, Activity.PASSIVE, frozenset({IP}),
                    frozenset({EntityType.SERVICE, D, EntityType.ASN, EntityType.ORGANISATION}), INFRA,
                    InstallRecipe("http"), timeout_s=40, priority=30, needs_secret="shodan",
                    summary="Exposed services, banners, hostnames, ASN and hosting organisation for an IP")
    URL = "https://api.shodan.io/shodan/host/{ip}"

    def __init__(self, client: httpx.Client | None = None) -> None:
        self._client = client

    def fetch(self, entity: EntityRef, secret: str | None) -> ParseResult:
        if not secret:
            raise PermissionError("no Shodan API key in the Keychain (sensai-osint keys set shodan)")
        client = self._client or httpx.Client(timeout=self.spec.timeout_s)
        response = client.get(self.URL.format(ip=entity.value), params={"key": secret, "minify": "true"})
        if response.status_code == 404:
            return ParseResult(findings=(Finding(entity=entity, attributes={"shodan": "no data"}, categories=INFRA),))
        response.raise_for_status()
        return self.parse(entity, response.text)

    def parse(self, entity: EntityRef, body: str) -> ParseResult:
        data = json.loads(body)
        links = []
        for port in sorted(set(data.get("ports", [])))[:200]:
            if service := ref(EntityType.SERVICE, f"{entity.value}:{port}/tcp"):
                links.append(Link(source=entity, target=service, relation="exposes", confidence=0.85))
        for host in data.get("hostnames", [])[:50]:
            if target := ref(D, host):
                links.append(Link(source=target, target=entity, relation="resolves_to", confidence=0.7))
        if (asn := data.get("asn")) and (target := ref(EntityType.ASN, asn)):
            links.append(Link(source=entity, target=target, relation="announced_by", confidence=0.9))
        if (org := data.get("org")) and (target := ref(EntityType.ORGANISATION, org)):
            links.append(Link(source=entity, target=target, relation="hosted_by", confidence=0.8))
        attributes = {k: data.get(k) for k in ("country_code", "isp", "os", "last_update", "vulns") if data.get(k)}
        if isinstance(attributes.get("vulns"), list):
            attributes["vulns"] = attributes["vulns"][:50]
        finding = Finding(entity=entity, attributes=attributes, categories=INFRA, confidence=0.85)
        return ParseResult(findings=(finding,), links=tuple(links))


class Nmap:
    """Active: TCP connect scan of the top 100 ports with light version detection. Scope and approval required."""

    spec = ToolSpec("nmap", "nmap", Activity.ACTIVE, frozenset({IP, D}), frozenset({EntityType.SERVICE}), INFRA,
                    InstallRecipe("brew", "nmap"), timeout_s=600, priority=90,
                    summary="Open ports and service versions (active; in-scope targets only, approved each time)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["nmap", "-sT", "-Pn", "--top-ports", "100", "-sV", "--version-light", "-T3",
                           "--max-retries", "2", "-oX", "-", entity.value])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        if not stdout.strip():
            return ParseResult()
        root = ElementTree.fromstring(stdout)
        findings, links = [], []
        for host in root.iter("host"):
            address = host.find("address")
            ip = ref(IP, address.get("addr", "")) if address is not None else None
            for port in host.iter("port"):
                state = port.find("state")
                if state is None or state.get("state") != "open" or ip is None:
                    continue
                service = ref(EntityType.SERVICE, f"{ip.value}:{port.get('portid')}/{port.get('protocol')}")
                if service is None:
                    continue
                svc = port.find("service")
                attributes = {k: svc.get(k) for k in ("name", "product", "version") if svc is not None and svc.get(k)}
                findings.append(Finding(entity=service, attributes=attributes, categories=INFRA, confidence=0.95))
                links.append(Link(source=ip, target=service, relation="exposes", confidence=0.95))
                if ip != entity:
                    links.append(Link(source=entity, target=ip, relation="resolves_to", confidence=0.9))
        return ParseResult(findings=tuple(findings), links=tuple(links))


class Subfinder:
    spec = ToolSpec("subfinder", "subfinder", Activity.PASSIVE, frozenset({D}), frozenset({D}), INFRA,
                    InstallRecipe("brew", "subfinder"), version_args=("-version",), timeout_s=300, priority=25,
                    summary="Passive subdomain enumeration from many public sources")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["subfinder", "-d", entity.value, "-silent", "-oJ", "-disable-update-check"])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        links = []
        for line in stdout.splitlines():
            try:
                host = json.loads(line).get("host", "")
            except json.JSONDecodeError:
                host = line.strip()
            if _under(host, entity.value) and host != entity.value and (target := ref(D, host)):
                links.append(Link(source=target, target=entity, relation="subdomain_of", confidence=0.8))
        return ParseResult(links=tuple(links[:1000]))


class Amass:
    spec = ToolSpec("amass", "amass", Activity.PASSIVE, frozenset({D}), frozenset({D}), INFRA,
                    InstallRecipe("brew", "amass"), version_args=("-version",), timeout_s=900, priority=60,
                    summary="Deeper passive subdomain enumeration (slower; runs after subfinder)")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["amass", "enum", "-passive", "-d", entity.value, "-timeout", "12"])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        names = {token.lower().rstrip(".") for line in stdout.splitlines() for token in line.split()
                 if _under(token, entity.value)}
        links = [Link(source=t, target=entity, relation="subdomain_of", confidence=0.75)
                 for name in sorted(names - {entity.value})[:1000] if (t := ref(D, name))]
        return ParseResult(links=tuple(links))


class DnsTwist:
    spec = ToolSpec("dnstwist", "dnstwist", Activity.PASSIVE, frozenset({D}), frozenset({D, IP}), INFRA,
                    InstallRecipe("brew", "dnstwist"), timeout_s=300, priority=70,
                    summary="Registered lookalike domains (typosquats, homoglyphs) that could impersonate the target")

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation:
        return Invocation(["dnstwist", "--registered", "--format", "json", entity.value])

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult:
        rows = json.loads(stdout or "[]")
        findings, links = [], []
        for row in rows[:500]:
            name = str(row.get("domain", "")).lower()
            if name == entity.value or not (target := ref(D, name)):
                continue
            findings.append(Finding(entity=target, attributes={"fuzzer": row.get("fuzzer"),
                                                               "mx": bool(row.get("dns_mx"))},
                                    categories=INFRA, confidence=0.8))
            links.append(Link(source=target, target=entity, relation="lookalike_of", confidence=0.8))
        return ParseResult(findings=tuple(findings), links=tuple(links))
