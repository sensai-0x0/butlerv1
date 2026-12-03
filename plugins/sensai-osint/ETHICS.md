# sensai-osint ethics

These rules are enforced in code (`policy.py`, `engine.py`, `admin/background.py`, `hooks/ethics_guard.py`). The admin can decide grey areas; nobody can override a hard limit.

## Every case

- A case names its subjects, its **purpose**, its **lawful basis**, and (for people) the **evidence** of that basis: a consent record, an engagement letter, a matter number. Bases allowed per subject kind are fixed in `cases.py`.
- Opening a case about a person needs the admin's Touch ID at that moment.
- Only the case's named subjects are researched. An identifier that may belong to someone else pauses.

## Hard limits (denied or dropped, never overridable)

| Limit | Enforcement |
|---|---|
| No special-category data: health, sexuality, religion, political opinions, ethnicity, trade-union membership, biometrics, criminal records | Tools built for it are denied; findings that contain it are dropped before storage (a count is kept) |
| No data about minors | Dropped |
| No precise location or tracking | Dropped; no location tools are shipped |
| No contacting the person, no logging in to anyone's accounts | No tool that does so is allowed |
| No active probing outside the authorised scope, and never in a person case | Denied |
| No background collection on people | Background cycles run only for organisation and infrastructure targets |
| No person data to cloud models | `report --for-cloud` withholds it; the session context and skills forbid pasting it elsewhere |

## Grey areas (paused or held for the admin's decision with a reason and Touch ID)

- Moving from an organisation or infrastructure case onto a person.
- A person identifier that is not a named subject of a person case.
- Any active probe, even inside scope.
- Tools that can surface home addresses; home addresses and stray personal contacts found in output.
- In Claude Code: running OSINT tools directly, allowing a pause, keeping a held finding, opening a person case, deleting a case (the ethics hook asks).

## Data handling

Person data is sealed per row; the store is a socket-only local PostgreSQL cluster on the FileVault volume; cases are kept until the admin deletes them, which removes all case data and keeps only the content-free, hash-chained audit trail. Supervisor integration receives shape-only signals (ages, counts, flags) — never entity values.
