---
name: osint-person
description: Research a named person's online presence inside a sensai-osint person case (public figure, private person with a lawful basis, or a self-exposure audit) — which sites hold accounts for their usernames (maigret, sherlock) or email addresses (holehe), and phone-number metadata (phoneinfoga). Presence only, never private content. Use only when a person case is already open.
---

# osint-person

Only for cases whose subject is a person (`public_figure`, `private_person`, `self`) — opened with a lawful basis, evidence and Touch ID (see `osint-case`).

```sh
<cli> skill <case> osint-person [--max-steps 25]
```

Tools: `maigret`, `sherlock` (usernames → accounts), `holehe` (email → sites where it is registered; no login, no messages), `phoneinfoga` (country, carrier, line type).

## Hard limits — never cross, never work around

- No special-category data (health, sexuality, religion, politics, ethnicity, biometrics, criminal records): such findings are dropped before storage.
- No minors, no precise location or tracking, no home addresses (held for review), no contacting the person, no logging in to anyone's account, no active probing.
- Only the case's named subjects: an identifier that may belong to **someone else** pauses for the person's decision.

Results are sealed at rest and never leave the Mac: use `<cli> report <case>` locally; `--for-cloud` withholds all person data.
