"""Every adapter: safe argv (no shell) and parsing of representative tool output into typed findings and links."""

from __future__ import annotations

import json
from pathlib import Path

import httpx
import pytest

from sensai_osint.adapters import default_registry, is_http, specs
from sensai_osint.adapters.infrastructure import Amass, CrtSh, Dig, DnsTwist, Nmap, Shodan, Subfinder, Whois
from sensai_osint.adapters.people import ExifTool, Holehe, Maigret, PhoneInfoga, Sherlock, TheHarvester
from sensai_osint.models import EntityRef, EntityType

DOMAIN = EntityRef(type=EntityType.DOMAIN, value="acme.example")
IP = EntityRef(type=EntityType.IP, value="203.0.113.9")
WORK = Path("/tmp")


def relations(result) -> set[tuple[str, str, str]]:
    return {(link.source.value, link.relation, link.target.value) for link in result.links}


def test_registry_is_consistent() -> None:
    registry = default_registry()
    assert len(registry) == 14 and next(s.name for s in specs(registry)) == "dig"
    for spec in specs(registry):
        assert spec.consumes and spec.summary
        assert is_http(registry[spec.name]) == (spec.binary is None)
        assert spec.install.command() is None or spec.install.command()[0] in {"brew", "pipx"}


def test_argv_never_uses_a_shell() -> None:
    for adapter in default_registry().values():
        if is_http(adapter):
            continue
        consumed = next(iter(adapter.spec.consumes))
        value = {"domain": "acme.example", "ip": "203.0.113.9", "username": "jdoe", "email": "j@acme.example",
                 "phone": "+61400000000", "document": "https://acme.example/a.pdf"}[consumed.value]
        argv = adapter.invocation(EntityRef(type=consumed, value=value), WORK).argv
        assert argv[0] == adapter.spec.binary and not any(c in " ".join(argv) for c in ";|&`$(")


def test_dig() -> None:
    out = ("acme.example. 300 IN A 203.0.113.9\nacme.example. 300 IN MX 10 mail.acme.example.\n"
           "acme.example. 300 IN NS ns1.dns.test.\nacme.example. 300 IN TXT \"v=spf1 -all\"\nbad line\n")
    result = Dig().parse(DOMAIN, out, {})
    assert relations(result) == {("acme.example", "resolves_to", "203.0.113.9"),
                                 ("acme.example", "mail_exchanger", "mail.acme.example"),
                                 ("acme.example", "name_server", "ns1.dns.test")}
    assert result.findings[0].attributes["spf"] == "v=spf1 -all"


def test_whois_separates_role_and_personal_contacts() -> None:
    out = ("Registrar: Example Registrar Ltd\nCreation Date: 2001-02-03T00:00:00Z\n"
           "Registry Expiry Date: 2027-01-15T00:00:00Z\nRegistrant Organization: Acme Pty Ltd\n"
           "Name Server: NS1.DNS.TEST\nRegistrant Email: jane.private@mail.test\nAbuse: abuse@registrar.test\n")
    result = Whois().parse(DOMAIN, out, {})
    assert result.findings[0].attributes["expires"] == "2027-01-15T00:00:00Z"
    categories = {f.entity.value: f.categories for f in result.findings[1:]}
    assert "personal_contact" in {c.value for c in categories["jane.private@mail.test"]}
    assert "professional_contact" in {c.value for c in categories["abuse@registrar.test"]}
    assert ("acme.example", "registered_to", "Acme Pty Ltd") in relations(result)


def test_crtsh_over_https() -> None:
    body = json.dumps([{"name_value": "www.acme.example\n*.dev.acme.example", "issuer_name": "CA"},
                       {"name_value": "acme.example.evil.test", "issuer_name": "CA"}])
    client = httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(200, text=body)))
    result = CrtSh(client).fetch(DOMAIN, None)
    assert relations(result) == {("www.acme.example", "subdomain_of", "acme.example"),
                                 ("dev.acme.example", "subdomain_of", "acme.example")}


def test_shodan_needs_a_key_and_parses_hosts() -> None:
    with pytest.raises(PermissionError):
        Shodan().fetch(IP, None)
    body = json.dumps({"ports": [443, 22], "hostnames": ["web.acme.example"], "asn": "AS64500", "org": "Acme",
                       "vulns": ["CVE-2024-0001"]})
    seen = {}

    def handler(request: httpx.Request) -> httpx.Response:
        seen["key"] = request.url.params.get("key")
        return httpx.Response(200, text=body)

    result = Shodan(httpx.Client(transport=httpx.MockTransport(handler))).fetch(IP, "k-123")
    assert seen["key"] == "k-123"
    assert ("203.0.113.9", "exposes", "203.0.113.9:443/tcp") in relations(result)
    assert result.findings[0].attributes["vulns"] == ["CVE-2024-0001"]
    missing = Shodan(httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(404)))).fetch(IP, "k")
    assert missing.findings[0].attributes == {"shodan": "no data"}


def test_nmap_xml() -> None:
    xml = ('<nmaprun><host><address addr="203.0.113.9"/><ports>'
           '<port protocol="tcp" portid="443"><state state="open"/><service name="https" product="nginx"/></port>'
           '<port protocol="tcp" portid="25"><state state="closed"/></port></ports></host></nmaprun>')
    result = Nmap().parse(DOMAIN, xml, {})
    assert [f.entity.value for f in result.findings] == ["203.0.113.9:443/tcp"]
    assert result.findings[0].attributes == {"name": "https", "product": "nginx"}
    assert Nmap().parse(DOMAIN, "", {}).findings == ()


def test_subdomain_tools_and_lookalikes() -> None:
    sub = Subfinder().parse(DOMAIN, '{"host":"api.acme.example"}\n{"host":"other.test"}\nplain.acme.example\n', {})
    assert {s for s, _, _ in relations(sub)} == {"api.acme.example", "plain.acme.example"}
    amass = Amass().parse(DOMAIN, "vpn.acme.example\nacme.example\nnoise\n", {})
    assert relations(amass) == {("vpn.acme.example", "subdomain_of", "acme.example")}
    rows = [{"fuzzer": "*original", "domain": "acme.example"},
            {"fuzzer": "homoglyph", "domain": "acrne.example", "dns_mx": ["mx"]}]
    twist = DnsTwist().parse(DOMAIN, json.dumps(rows), {})
    assert relations(twist) == {("acrne.example", "lookalike_of", "acme.example")}
    assert twist.findings[0].attributes == {"fuzzer": "homoglyph", "mx": True}


def test_theharvester_reads_its_output_file() -> None:
    files = {"harvest.json": json.dumps({"emails": ["sales@acme.example", "someone@gmail.test"],
                                         "hosts": ["www.acme.example:1.2.3.4", "acme.example"]})}
    result = TheHarvester().parse(DOMAIN, "", files)
    categories = {f.entity.value: {c.value for c in f.categories} for f in result.findings}
    assert categories == {"sales@acme.example": {"professional_contact"},
                          "someone@gmail.test": {"personal_contact"}}
    assert ("www.acme.example", "subdomain_of", "acme.example") in relations(result)


def test_exiftool_downloads_over_https_only() -> None:
    doc = EntityRef(type=EntityType.DOCUMENT, value="https://acme.example/report.pdf")
    assert ExifTool().invocation(doc, WORK).prepare_downloads == {"document": doc.value}
    with pytest.raises(ValueError):
        ExifTool().invocation(EntityRef(type=EntityType.DOCUMENT, value="http://acme.example/a.pdf"), WORK)
    out = json.dumps([{"Author": "Jane Doe", "Creator": "Microsoft Word", "Company": "Acme Pty Ltd"}])
    assert relations(ExifTool().parse(doc, out, {})) == {(doc.value, "authored_by", "Jane Doe"),
                                                         (doc.value, "produced_by", "Acme Pty Ltd")}


def test_account_presence_tools() -> None:
    user = EntityRef(type=EntityType.USERNAME, value="jdoe")
    maigret = {"report_jdoe_simple.json": json.dumps({"GitHub": {"url_user": "https://github.com/jdoe",
                                                                  "status": {"status": "Claimed"}},
                                                       "Foo": {"url_user": "https://foo.test/jdoe",
                                                               "status": {"status": "Available"}}})}
    assert [f.entity.value for f in Maigret().parse(user, "", maigret).findings] == ["github.com:https://github.com/jdoe"]
    sherlock = "[*] Checking\n[+] GitHub: https://github.com/jdoe\n[-] Nope: Not Found\n"
    assert len(Sherlock().parse(user, sherlock, {}).findings) == 1
    email = EntityRef(type=EntityType.EMAIL, value="j@acme.example")
    holehe = "[+] spotify.com\n[-] twitter.com\n[+] instagram.com\n"
    assert {f.attributes["site"] for f in Holehe().parse(email, holehe, {}).findings} == {"spotify.com",
                                                                                          "instagram.com"}


def test_phone_metadata_only() -> None:
    phone = EntityRef(type=EntityType.PHONE, value="+61400000000")
    out = "Valid: true\nCountry: AU\nCarrier: Example Mobile\nLine type: mobile\n"
    assert PhoneInfoga().parse(phone, out, {}).findings[0].attributes == {
        "country": "AU", "carrier": "Example Mobile", "line_type": "mobile", "valid": "true"}
