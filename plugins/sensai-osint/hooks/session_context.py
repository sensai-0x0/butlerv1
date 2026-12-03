#!/usr/bin/env python3
"""SessionStart: tell the session where the sensai-osint CLI lives and the rules it enforces. Standard library only."""

import json
import os
from pathlib import Path

root = Path(os.environ.get("CLAUDE_PLUGIN_ROOT") or Path(__file__).resolve().parents[1])
context = (
    f"sensai-osint is installed. Its CLI is `{root}/bin/sensai-osint` (JSON output). Every OSINT step goes through "
    "it: open a case first (purpose, lawful basis, scope), then run skills or playbooks. Never run OSINT tools "
    "(nmap, maigret, sherlock, holehe, theHarvester, amass, subfinder, dnstwist, phoneinfoga) directly. Paused steps "
    "and held findings are the person's decision (Touch ID); never decide them yourself. Hard limits cannot be "
    "overridden: no special-category data, minors, precise location, contacting a person, or active probing outside "
    "the authorised scope. Data about people is never sent to a cloud model; use `report --for-cloud` for "
    "organisation and infrastructure analysis."
)
print(json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": context}}))
