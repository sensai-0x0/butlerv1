---
name: osint-case
description: Open, inspect, close or delete a sensai-osint investigation case — the required first step before any OSINT on a named organisation, domain, public figure, private person or yourself. Use when the user wants to investigate or research a named entity, start due diligence, or check what a case has found so far. Admin only.
---

# osint-case

Every OSINT step runs inside a case. A case records **what** is investigated (subjects), **why** (purpose and lawful basis), **what evidence** supports that basis, and **what may be actively probed** (scope). Nothing runs without one.

The CLI is `${CLAUDE_PLUGIN_ROOT}/bin/sensai-osint` (the session context also gives its absolute path). Output is JSON.

## 0. Admin session

All commands need the admin to be logged in. If a command returns `"admin: not logged in"`, ask the user to run `! <cli> admin login` themselves — never type or ask for the password in chat.

## 1. Open a case

Write a TOML file and open it:

```toml
title = "Acme vendor review"
subject_kind = "organisation"      # infrastructure | organisation | public_figure | private_person | self
basis = "due_diligence"            # consent | due_diligence | legal_claim | safety | self | authorised_security_test | public_interest_research
purpose = "Assess Acme's external security posture before signing a supply contract"
evidence = "Procurement ticket PR-2291"   # required for person cases
max_depth = 3                      # how far findings may compound (1–6)
step_budget = 60
subjects = [{ type = "domain", value = "acme.example" }]

[scope]                            # only for ACTIVE probing (nmap); passive lookups need no scope
domains = ["acme.example"]
authorisation = "SOW-7 signed by Acme CISO, 2026-11-30"
```

```sh
<cli> case open case.toml
```

- Person cases (`public_figure`, `private_person`, `self`) need a fitting basis, evidence, and the person's Touch ID; the ethics hook will also ask. Never invent a basis or evidence — ask the user.
- Never put special-category data (health, sexuality, religion, politics, ethnicity, biometrics), minors or locations in a case.

## 2. Inspect, close, delete

```sh
<cli> case list
<cli> case status <case>    # entities, steps used, pending decisions, held findings, next useful steps
<cli> case close <case>     # no more steps; data kept until deleted
<cli> case delete <case>    # removes all case data (Touch ID); the audit trail stays
```

Next: run a skill (`osint-infrastructure`, `osint-organisation`, `osint-person`), a playbook (`osint-pivot`), then `osint-report`.
