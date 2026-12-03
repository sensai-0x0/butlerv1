---
name: osint-infrastructure
description: Map the internet-facing infrastructure of an open sensai-osint case — DNS records, WHOIS registration, subdomains (certificate transparency, subfinder, amass), lookalike domains (dnstwist), exposed services and vulnerabilities (Shodan), and, only for in-scope targets with approval, active port scans (nmap). Use for attack-surface, domain or IP questions inside a case.
---

# osint-infrastructure

Runs the infrastructure tools over every domain and IP the case already knows, cheapest and most passive first. Each result becomes new entities (subdomains, IPs, services, name servers, ASNs) that the next step picks up, so the map compounds up to the case's `max_depth`.

```sh
<cli> skill <case> osint-infrastructure [--max-steps 40]
<cli> step <case> <tool> <type:value>     # one specific step, e.g. step case-1 dnstwist domain:acme.example
```

Tools (in run order): `dig`, `crtsh`, `whois`, `subfinder`, `shodan` (needs `<cli> keys set shodan`), `amass`, `dnstwist`, `nmap`.

## Rules the engine enforces

- **Passive** tools run freely inside the case.
- **nmap is active**: outside the case `[scope]` it is denied outright; inside scope it pauses for the person's approval every time.
- Contacts found in WHOIS are screened: role addresses are kept, personal addresses are held for review in organisation cases.
- A missing tool returns `missing_tool` with the install command — use `osint-tooling`, don't install it yourself.

Read the outcomes: `ran` (with new entities), `paused` (needs the person — see `osint-pivot` §decisions), `denied` (a hard limit; do not try to work around it), `failed`.
