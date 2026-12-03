"""Tool registry. Adding a tool = one adapter class here; the planner, ethics policy and tooling read its spec."""

from __future__ import annotations

from sensai_osint.adapters.base import Adapter, HttpAdapter, ToolSpec
from sensai_osint.adapters.infrastructure import Amass, CrtSh, Dig, DnsTwist, Nmap, Shodan, Subfinder, Whois
from sensai_osint.adapters.people import ExifTool, Holehe, Maigret, PhoneInfoga, Sherlock, TheHarvester

AnyAdapter = Adapter | HttpAdapter


def default_registry() -> dict[str, AnyAdapter]:
    adapters: list[AnyAdapter] = [Dig(), Whois(), CrtSh(), Subfinder(), Shodan(), TheHarvester(), ExifTool(),
                                  Maigret(), Holehe(), Sherlock(), PhoneInfoga(), Amass(), DnsTwist(), Nmap()]
    return {a.spec.name: a for a in adapters}


def specs(registry: dict[str, AnyAdapter]) -> list[ToolSpec]:
    return sorted((a.spec for a in registry.values()), key=lambda s: (s.priority, s.name))


def is_http(adapter: AnyAdapter) -> bool:
    return adapter.spec.binary is None
