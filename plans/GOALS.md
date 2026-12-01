---
title: "Butler / Workflow Mirror — Product End-State Goals"
---

# Butler Product Goals (End State)

> **"Your work, one step ahead." / "Grammarly for workflows."**  
> Butler is not another place to do work. It is a quiet, local-first workflow layer embedded across the tools you already use (macOS, Chrome, IDE, Notes, and Notion-style databases)—taking the burden of remembering and carrying context off your mind without taking decisions out of your hands.

## 1. End-State Capabilities (Across Three Generations)

1. **Generation 1 — Immediate Contextual Foresight (*"That's where I was going."*)**
   - Delivers day-one value with zero setup, onboarding, or prior history.
   - Surfaces a single, quiet, verifiable next step at natural workflow breakpoints.
2. **Generation 2 — Habit Recognition & Teachable Routines (*"That's how I work."*)**
   - Recognizes repeated local tool sequences (e.g., after 3–5 similar runs), proposes an explicit, editable workflow plan, and improves from user corrections.
   - Reads back trigger, scope, and effect in plain language; users can inspect, edit, pause, reuse, or forget any workflow.
3. **Generation 3 — Bounded Cross-Tool Handoffs (*"I didn't have to carry that between tools."*)**
   - Coordinates work across macOS companion services, Chrome MV3, LLMs, Notes, and structured databases via `butler-bridge` (Chrome Native Messaging + local IPC).
   - Reference vertical (**Workflow Mirror PoC**): `Meeting note -> grounded extraction -> project-update draft -> schema-checked Notion-style database update (field-level diff preview + explicit approval) -> follow-up tasks` completed in **under 3 minutes** with **zero unapproved writes** and **100% source traceability**.

## 2. Non-Negotiable Product Invariants

- **Reveal, then decide:** Separate passive awareness (*"there's something here"*) from inspection (*"here's what would happen"*) and execution. Never steal focus, hijack `Tab`/typing, or auto-execute consequential writes.
- **Proposal, not instruction:** Treat all LLM output as a draft/proposal validated against typed JSON schemas and live target schemas (`describe_schema` before any database write).
- **Strict authority isolation:** Thin browser/editor capture layers only propose or relay `Task Envelope`s; the authoritative macOS host owns planning, typed allow-listed tools, Keychain credentials, approval gates, audit logs, and rollback snapshots.
- **Learn the pattern, not the person:** Observation, taught routines, and authorized permissions stay strictly separated. Learning defaults to off / requires explicit confirmation, fails closed on missing consent, and never monitors screens, microphones, clipboards, or arbitrary web browsing.
- **Local-first & privacy-preserving:** No cloud dependency for workflow memory; no raw credentials, full page dumps, or keystrokes in logs or metrics.

## 3. The 10.0/5.0 Bar

Butler succeeds not when someone says "wow" in a demo, but when they turn it off and immediately feel the extra manual context-carrying return—first missing the right destination being ready, then missing personal routines surfacing unprompted, and finally missing safe, auditable cross-tool handoffs.
