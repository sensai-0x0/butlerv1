---
title: "Butler — Product End-State Goals"
---

# Butler Product Goals (End State)

> **"Your work, one step ahead."**  
> Butler is not another place to do work. It is a quiet, local-first workflow layer embedded inside the tools you already use—taking the burden of remembering and carrying context off your mind without taking decisions out of your hands.

## 1. End-State Capabilities (Across Three Generations)

1. **Generation 1 — Immediate Contextual Foresight (*"That's where I was going."*)**
   - Delivers value on day one with zero setup, onboarding, or user history.
   - Surfaces a single, quiet, verifiable next step at natural workflow breakpoints (e.g., opening the matching test after saving a source file).
2. **Generation 2 — Habit Recognition & Teachable Routines (*"That's how I work."*)**
   - Notices repeated local workflow patterns (with opt-in, local-only observation) and lets users turn habits into explicit, inspectable routines using a single sentence.
   - Reads back trigger, scope, and effect in plain language before saving; users can inspect, edit, pause, or disable any routine.
3. **Generation 3 — Bounded Cross-Tool Handoffs (*"I didn't have to carry that between tools."*)**
   - Connects work across the IDE (VS Code), browser (Chrome MV3), and desktop (macOS app via `butler-bridge`) so users no longer act as the manual messenger between editors, test runners, docs, and issue/PR tools.
   - Separates staging/drafting from irreversible external effects (posting, committing, merging, deploying) with explicit plan previews and plain reporting of what succeeded, what failed, and what was left undone.

## 2. Non-Negotiable Product Invariants

- **Reveal, then decide:** Separate passive awareness (*"there's something here"*) from inspection (*"here's what would happen"*) and execution. Never steal focus, hijack `Tab`/typing, auto-execute, or show persuasive justifications instead of checkable evidence.
- **Strict authority isolation:** Context observers only emit snapshots; recommenders only propose; isolated Action Runners revalidate targets and execute a closed set of bounded actions.
- **Learn the pattern, not the person:** Observation, taught routines, and authorized permissions stay strictly separated. Learning defaults to off, fails closed on missing consent, and never trains on Butler's own navigation or dismissals.
- **Local-first & privacy-preserving:** No cloud profile dependency for core workflows; no raw source code, URLs, page bodies, or keystrokes in logs or metrics.

## 3. The 10.0/5.0 Bar

Butler succeeds not when someone says "wow" in a demo, but when they turn it off and immediately feel the extra manual context-carrying return—first missing the right file being ready, then missing personal routines surfacing unprompted, and finally missing seamless cross-tool handoffs.
