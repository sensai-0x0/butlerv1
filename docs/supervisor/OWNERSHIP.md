---
title: Supervisor ownership register
status: Proposed (awaiting human review; task P0.5)
date: 2026-12-02
---

# Supervisor ownership register

| Artefact | Source of truth | Version id | Owner (approves changes) | Supervisor may |
|---|---|---|---|---|
| Charter, authority, threat model, classification, this register | `docs/supervisor/*.md` | git commit | Repository owner (human) | Read |
| `policy.json` | `docs/supervisor/policy.json` | sha256 pinned in Butler.app | Repository owner (human) | Read the hash-checked mirror |
| Supervisor event and record contracts | `shared/schemas/supervisor/` | `$id` + `schemaVersion` | Contract owner: `architect` role, human approval | Propose (repo report) |
| Runtime contracts | `shared/schemas/runtime/` | `$id` | Contract owner | Propose (repo report) |
| Worker prompts | `core/intelligence/src/butler_runtime/prompts/<family>-v<n>.md` | `promptVersion` | Repository owner | Select among shipped versions (`bundle.prompt_select`); propose new text (repo report) |
| Model tier table and profiles | `runtime/model_router.py` defaults, overridden by the active bundle | `bundleVersion` | Person, for the active bundle; repository owner for the defaults | Propose a bundle |
| Retrieval plan | `orchestration/retrieval_plan.py` defaults, overridden by the bundle | `bundleVersion` | As above | Propose a bundle |
| Behaviour bundles | `supervisor.sqlite` `bundle_versions` (candidates); `~/Library/Application Support/Butler/bundles/<sha256>.json` (promoted) | sha256 | Person (Touch ID) | Create candidates, never activate them |
| Golden evals and thresholds | `core/intelligence/evals/` + `manifest.sha256` | manifest hash | Repository owner | Read; propose eval cases (repo report) |
| Approved lessons (product memory) | `EncryptedStore` `lessons` | row id | Person | Propose lifecycle changes (`memory.lifecycle`) |
| Supervisor store and migrations | `core/intelligence/supervisor/storage/` | Alembic revision | `butler_supervisor` maintainers | Own |
| Approval signing key | Keychain, Butler.app | key id | Person / Butler.app | None |
| Engineering intelligence | `engineering-intelligence/` | — | Repository owner | None (ADR-0003) |

## Anti-collision rules for building this

These apply the task document's §4 to this repository.
- One owner per file during a phase. Shared schemas change only in the contracts phase (S1) or through an explicit contract change.
- Subagents (`architect`, `macos-engineer`, `learning-engineer`, `evaluation-engineer`, `security-reviewer`, `ux-reviewer`) return proposals. The main session verifies and integrates them.
- Every commit names its phase and task ids, and states its test evidence and migration impact.
