---
name: osint-organisation
description: Profile an organisation inside an open sensai-osint case — registrations, domains, email address patterns (theHarvester), public documents and their author/company metadata (exiftool). Use for company due diligence, vendor review or brand protection questions. Moving from the organisation onto a named person pauses for the person's decision.
---

# osint-organisation

```sh
<cli> skill <case> osint-organisation [--max-steps 30]
<cli> step <case> exiftool document:https://acme.example/annual-report.pdf
```

Tools: `whois`, `crtsh`, `dig`, `theharvester` (emails and hosts from public search sources), `exiftool` (metadata of a public document, downloaded over HTTPS into the sandbox).

## What to expect

- Email addresses on the organisation's own domain are professional contacts and are kept; others are held for review.
- Document authors become `person` entities. Researching any of them further is a **pivot onto a person**: the engine pauses that step until the person decides, with a recorded reason. Do not try to research the individual another way.
- Head-office and other street addresses found in results are held for review rather than stored.

Combine with `osint-infrastructure` (or use the `organisation-profile` playbook) for the full picture, then `osint-report`.
