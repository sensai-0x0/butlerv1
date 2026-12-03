---
name: osint-tooling
description: Check and manage the OSINT tools behind sensai-osint — which are installed and at what version, install a missing tool on first use with the admin's approval, store API keys (Shodan) in the Keychain, run the health check, and manage quiet background collection (watch targets, collection cycles, the trigger-policy evaluation). Use when a step reports missing_tool, a key is missing, or the admin asks about background collection.
---

# osint-tooling

```sh
<cli> doctor                         # database, audit chain, FileVault, tools
<cli> tools                          # inventory: installed, version, install command
<cli> tools install <tool>           # shows the exact brew/pipx command, needs Touch ID, records the version
<cli> keys set shodan                # the admin types the key; it goes straight to the Keychain
```

Installing changes the Mac: only run `tools install` when the admin asks or confirms. Never put an API key in a command, file or chat — `keys set` prompts for it without echo.

## Quiet background collection (admin)

Organisation and infrastructure targets can be collected in the background; people never are.

```sh
<cli> admin watch add <case> domain:acme.example --playbook attack-surface --refresh-days 7
<cli> admin watch list | admin due | admin cycle [--watch <id>]
<cli> admin background enable|disable|run   # `run` is what a scheduled job calls; grey steps queue silently
<cli> admin eval-triggers                   # scores the trigger policy on labelled scenarios (Supervisor benchmark)
```
