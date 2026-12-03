---
name: osint-pivot
description: Compound an open sensai-osint case — let the engine pick the next useful tool for every newly found entity (multi-step, cross-skill), or run a named playbook (attack-surface, organisation-profile, person-due-diligence, self-exposure). Also how to read and present paused decisions and held findings to the person. Use after osint-case when the user wants a thorough or multi-step investigation.
---

# osint-pivot

The engine keeps choosing the next (tool, entity) pair from what the case has found so far — passive and cheap first, shallow before deep — until the step limit, the case budget or `max_depth` stops it. Paused and denied steps don't stop the others.

```sh
<cli> skill <case> osint-pivot --max-steps 30
<cli> playbooks                         # list
<cli> playbook <case> attack-surface    # staged multi-step workflow
<cli> case status <case>                # what it would do next
```

## Decisions belong to the person

The ethics hook and the engine **pause** grey-area steps: moving from an organisation onto a person, an identifier that may be someone else, an active scan in scope, a tool that can reveal home addresses. They **hold** grey findings (home addresses, personal contacts in an organisation case).

```sh
<cli> pauses <case>        # show each pause with its reasons — present them to the person verbatim
<cli> quarantine <case>    # held findings and why they were held
```

Only the person decides, with a reason and Touch ID:

```sh
<cli> decide <pause> --allow|--deny --reason "…"
<cli> hold <item> --keep|--discard --reason "…"
```

Never run `decide --allow` or `hold --keep` on your own initiative; ask the person and let them run it or confirm it. **Denied** steps are hard limits — report them, don't route around them.
