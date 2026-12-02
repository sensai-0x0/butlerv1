# Engineering intelligence

How Butler understands an engineer's work: what it observes, how it recognises a workflow, what it remembers, who is allowed to act, how it finds context, and how we know any of it is good enough. These docs describe the system as built. Where the design docs in `docs/processed/` and the code disagree, the code wins and the gap is written down.

## The loop

```
 observe ──► recognise ──► offer ──► decide ──► act ──► learn
 (structure    (runs,        (one quiet   (user:     (one allowed   (opt-in, never
  only)         workflow      cue)         open /     effect, after   from Butler's
                names)                     dismiss)   approval)       own actions)
```

Every arrow has a guard. Observation is structural and explicit (page structure, never text or keystrokes). Recognition is a proposal with a confidence, never permission. Offering is one cue at a time. Acting needs the user's decision, and writes also need approval. Learning is off until the user turns it on, and is erased the moment they turn it off.

## Read in this order

| Doc | Answers |
|---|---|
| [architecture.md](architecture.md) | What runs where, which component owns what, and how data moves. |
| [memory-model.md](memory-model.md) | What Butler remembers, for how long, where, and how it forgets. |
| [memory-hierarchy/](memory-hierarchy/README.md) | How the agents that build Butler remember: the five-tier engineering memory, who may change it, and rules for agents. |
| [governance.md](governance.md) | Who decides: consent, the tool gate, approvals, privacy lines, and model limits. |
| [retrieval.md](retrieval.md) | How context is fetched when Butler needs it, and what it may never fetch. |
| [evaluation.md](evaluation.md) | How models, contracts, UI and privacy are tested, and what counts as evidence. |
| [goals.md](goals.md) | Guided Goals: blueprints, goal plans, the deterministic stage state machine, and documents. |
| [adr/](adr/README.md) | Decisions and why we made them. |
| [operations/](operations/README.md) | Runbooks: verify, train, set up the bridge, change tokens, debug sync. |

The bridge protocol itself lives with its schemas in [`shared/bridge/`](../../shared/bridge/README.md).

**Two things share this name.** These docs describe Butler, the product. The [`engineering-intelligence/`](../../engineering-intelligence/README.md) package at the repo root is the memory of the *agents that build Butler*: it captures sessions, proposes knowledge for human approval, and retrieves it for later work (governed by `.agents/rules/engineering-intelligence.md`). Its ADR tooling writes to [adr/](adr/README.md) here, so architecture decisions have one home.

## Status

| Capability | State |
|---|---|
| Chrome: structural trail, runs, workflow naming, recording, Actions | Built and tested |
| Chrome ⇄ Mac: consent push, activity sync, saved-workflow outbox | Built and tested per side; no live cross-process test |
| Mac: panel, meeting-note → project update with approval and rollback | Built and tested |
| Workflow recognizer (browser), next-step model | Trained on synthetic data only; see [evaluation.md](evaluation.md) |
| Persistent learned habits on the Mac (`observed_transitions`) | Table exists, nothing writes it yet |
| Candidate offers in Chrome (`candidate_offer` → Open/Dismiss) | Not built |
| VS Code surface (Gen 1 "open related test") | Specified in the architecture guide, not built |
| Gen 3 (running tasks, posting, cloud inference, sync across devices) | Out of scope until asked |
