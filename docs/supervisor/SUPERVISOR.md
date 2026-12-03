# How the Supervisor works

The Supervisor is Butler's metacognition for its in-app AI: it watches **how** Butler's answers are produced, works out what could be better, and proposes changes that **a person approves**. It never sees what the person asked, what Butler answered, or anything in their memory, and it can never change Butler by itself.

This page describes the function as built (S0–S9) and as planned. Rationale lives in the ADRs (0020–0023), rules in `.agents/rules/supervisor.md`, the constitution in [CHARTER.md](CHARTER.md) and [AUTHORITY.md](AUTHORITY.md), and the tables in [PROCESS-LOG.md](PROCESS-LOG.md).

## 1. Three layers and one authority

| Layer | What it is | Component | Authority |
|---|---|---|---|
| Object level | Doing the person's work: chat, summarise, extract, draft, plan | `butler_runtime` workers | Proposes only |
| Operational | How that work is done: model routing, complexity tier, retrieval plan, supervision level, prompt version | `butler_runtime` orchestration, driven by the active **behaviour bundle** | Reads the bundle; cannot change it |
| Meta | Examining the two layers above | `butler_supervisor` (Python, its own process) | Findings and proposals only |
| Governance | Deciding | Swift in `Butler.app` (Touch ID or Mac password, signed approvals) | The only authority |

The rule that ties them together: **the Supervisor observes and proposes; the person decides; Swift disposes.**

## 2. Two memory hierarchies that never mix

| | Product memory (the person's) | Supervisor memory (Butler's memory about itself) |
|---|---|---|
| Owner | Swift, in the encrypted store | `butler_supervisor`, in `supervisor.sqlite` |
| Tiers / types | working, episodic, semantic, procedural | episodic, semantic, procedural, normative, hypothesis, task_state |
| Contents | Notes, history, routines, approved lessons | Events, reflections, findings, proposals, experiments, promoted bundles |
| Who writes | The person (lessons are approved one by one) | The Supervisor, with an `epistemic_status` on every row |
| Can the other read it? | The Supervisor **never** reads it | Product AI never reads it |

The Supervisor's store is the one narrow exception to "Swift owns all storage" (ADR-0020). It holds supervisory data only, is sealed with a key Swift keeps in the Keychain, and its audit table is append-only and hash-chained.

## 3. Per turn: reflection and the reasoning card (S3, shipped)

Every answer from the runtime carries a **turn reflection**: a shape-only record of which memory tiers were asked for, returned and cited, citation coverage, confidence, what was missing, the card status and whether a lesson was offered. The supervision level, set per request, decides how much happens:

| Level | Effect |
|---|---|
| `none` | Nothing beyond the answer |
| `reflect` | Deterministic reflection, no extra model call |
| `card` | After the answer streams, one fast-tier `reflect.card` call writes a **reasoning card** (collapsed by default) and may propose a **lesson** |

A slow or invalid card never costs the person their answer. Lessons are offered only when learning is on, and each one becomes product memory only after the person approves it (`LessonCenter`).

## 4. Observation and ingestion (S4, shipped)

### What is observed

Butler.app turns what it already sees into **shape-only events**: enums, counts, durations, versions and keyed references, never text.

| Event | Produced when | Producer |
|---|---|---|
| `model.call` | Any runtime call finishes (tier, model, prompt and bundle version, tokens, cost, latency, outcome) | `RuntimeTraceRecorder` |
| `turn.reflection` | The answer carried a reflection (linked to its `model.call` by causation) | `RuntimeTraceRecorder` |
| `user.correction` | The person retries, stops an answer, or asks for the larger model | `ConversationViewModel` |
| `lesson.decided` | A lesson is approved, approved after editing, or declined | `LessonCenter` |
| `goal.decided` | A suggested goal is approved or declined | `SuggestedGoalCenter` |
| `memory.search` | The runtime searched memory for context or through the tool (tiers requested, hits per tier, sensitive hits); joined to its turn | `MemorySearchBroker`, `ToolProposalBroker` |
| `tool.proposal` | The runtime proposed a tool and Butler decided (tool name and outcome only); joined to its turn | `ToolProposalBroker` |
| `eval.run`, `approval.decided`, `deployment.recorded` | Contracted now; produced from S6 and S7 | — |

Identifiers are never raw. Sessions, turns, lessons and goals become references keyed by the installation's blind-index key (`EncryptedStore.supervisorRef`): equal inputs give equal references, so the process log can follow a case, but nothing about the original id can be recovered without the key. The runtime names the model request on every host call (`requestId`, set once per call through a context variable), so memory searches and tool proposals carry the same turn reference as that call's `model.call`; a host call that names no request becomes its own case. Optional fields that would not satisfy the contract (an unexpected prompt-version string, for example) are left out rather than sent. `SupervisorEventFactory` is pure and unit-tested; the payload hash is canonical JSON, so Swift and Python compute the same value.

### How it travels

```
RuntimeTraceRecorder ─┐
Conversation, lessons,├─► SupervisorFeed ─► supervisor_outbox ─► SupervisorController ─► stdio frames ─► butler-supervisor-serve
goals, brokers ───────┘   (only when on)    (sealed, bounded)    (drain + backoff)                         (validate, store, project)
```

1. **Outbox.** Events are sealed into `supervisor_outbox` in the encrypted store (migration v11). A model call's telemetry record and its Supervisor events are written **in the same transaction**, so one never exists without the other. The outbox is bounded (10,000; oldest dropped first), and nothing is written while the Supervisor is off.
2. **Delivery.** `SupervisorController` drains up to 100 events every few seconds over the Supervisor's stdin/stdout (4-byte little-endian length + JSON, the same framing as the runtime). Delivery is at least once: a failed batch is deferred with exponential backoff (5 s up to 10 min), and the Supervisor deduplicates by `event_id`.
3. **Ingestion.** `supervisor.ingest` judges each event on its own; one bad event never fails the batch. An event is accepted, a duplicate (same id and hash), or **dead-lettered** with a reason: `invalid_schema` (including any key outside the contract, which is how free text is refused), `payload_hash_mismatch`, `conflicting_duplicate`, `wrong_workspace` or `not_an_object`. Late events are accepted; both `occurred_at` and `recorded_at` are kept.
4. **Process log.** Each accepted event is projected, in the same transaction, into the OCEL 2.0 tables, ready for process mining (`pm_flat_log`, `pm_directly_follows`, `butler-supervisor export-ocel`).
5. **Health.** `supervisor.status` reports mode, event count, dead letters and the largest ingest lag. The settings card shows whether the Supervisor is running and how many observations were delivered.

### The process and its handshake

Butler.app launches `butler-supervisor-serve` (in development through `uv run`, with a scrubbed environment, closed descriptors and a private working directory) and opens with `supervisor.hello`, which carries:

- the 32-byte **store key** (generated once, kept in the Keychain, never on disk elsewhere);
- the **public half** of the Ed25519 approval key (the private half stays in the Keychain; it signs approvals from S7, so the Supervisor can verify an approval but never create one);
- the workspace reference and mode (`observe` in S4);
- the **pinned policy hash**: the Supervisor refuses to start if `docs/supervisor/policy.json` does not match the hash compiled into Butler (`SupervisorPolicy.pinnedSHA256`; a test fails if the two drift, so changing the policy is always a reviewed human change).

Only then is the store opened. A store created for another workspace or with another key refuses to open. Methods of later phases answer `not_allowed`. stdout carries frames only. If the process exits unexpectedly, Butler restarts it with backoff, at most five times.

### Switching it on

The Supervisor is **off by default**. It runs only while the person has turned it on in Settings → Supervisor **and** cloud inference is on; turning either off stops the process and stops recording. Refreshes are serialised, so toggling quickly never launches two processes.

## 5. Session reflection and the Supervisor's memory (S5, shipped)

Once a session ends, the Supervisor looks back at how it went and writes down what it learned **about Butler**.

### When it reflects

Never per event. Butler.app asks for a reflection (`supervisor.reflect`) when:
- a conversation is forgotten (`sessionEnded`);
- a session has been quiet for 30 minutes;
- ingest reports the session **due**: three or more failure signals since its last reflection (`reflect_due` on the ingest result).

The Supervisor then applies its own gates, from the pinned policy, and answers with a reason when it declines:
- `mode`: reflection needs the `reflect` mode, which Butler asks for only when it can serve model calls;
- `interval`: at least 30 minutes since this session's last reflection;
- `no_events`: nothing new since then;
- `budget`: at most 20 Supervisor model calls a day, each counted in the audit log before it is made.

### How it reflects

1. **Evidence.** It selects the session's events, including memory searches and tool proposals joined to the session's turns, and builds a bounded bundle: up to 56 recent events and 8 checks, each with the evidence id a claim must cite.
2. **Deterministic checks.** Eight detectors count known failure patterns: memory returned but not cited, procedural memory unused, retries or larger-model requests, stopped answers, failed reasoning cards, failed or timed-out calls, empty memory searches, and refused tools. A check that reaches its threshold *fires* and becomes independent evidence. The model never decides what fired.
3. **Prior knowledge.** It searches its **own** memory (semantic, hypothesis and procedural rows about the fired patterns). It never reads product memory.
4. **One model call.** It asks Butler.app for `host.model.generate` with profile `supervise.reflect` (standard tier, prompt `supervise-v1`). Butler runs it through the runtime under the same consent, routing and output validation as any other call. The runtime gives `supervise.*` calls no product-memory context, whatever the caller asks. The Supervisor never sees a key. While it waits, it keeps answering Butler's other requests; a second reflection is refused as a conflict.
5. **Grounding.** The model's claims are untrusted and are relabelled:
   - citations the bundle did not contain are dropped;
   - an observed or inferred claim left without evidence becomes a hypothesis;
   - "verified" becomes "observed", because the model can never verify;
   - "decision" becomes a hypothesis, because decisions belong to governance;
   - candidate lessons are always hypotheses.

   Fired checks are added as observed claims cited to the check itself. If the model is unavailable, the reflection is written from the checks alone (`deterministic-v1`).

### What it writes

| Record | Rule |
|---|---|
| **Reflection** | One per session reflection, accepted, with its evidence (≤64) and the versions it inspected (detectors, prompt, model) |
| **Finding** | One per failure pattern, deduplicated by a signature over category, component and pattern. `identified` the first time; `substantiated` once a second session supports it; a `resolved` finding that fires again goes back to `investigating`; `disputed` and `superseded` are never reopened. Every change is a new revision with evidence links |
| **Episodic memory** | One row per reflection, summarising its grounded claims, for later retrieval |

Converting findings into hypothesis memory, the hypothesis lifecycle and pruning are the Supervisor's memory loops: see [MEMORY-LOOPS.md](MEMORY-LOOPS.md) (ADR-0027). Nothing here can approve, promote or change Butler.

### How it is checked

`butler-supervisor-eval` runs the labelled `supervisor_reflection` suite: sessions with a scripted model, scored on four gates.
- detection: the checks fire exactly as labelled;
- grounding: every factual claim cites held evidence;
- labels: fabricated citations, "verified", "decision" and lessons are downgraded as labelled;
- privacy: free text is dead-lettered and never reaches the model or the store.

All four must score 1.0, and the verify gate runs the suite. A real-process test runs the whole loop: Swift → Supervisor → Swift → runtime (fake provider) → Supervisor.

## 6. Proposals, behaviour bundles and experiments (S6, shipped)

A substantiated finding can become an **improvement proposal**. A proposal that changes Butler's behaviour is tested before any person sees it.

### Behaviour bundles

A bundle is Butler's operational layer as one canonical JSON document:
- profiles and their tiers;
- the cloud tier table;
- the retrieval plan: which memory tiers each task family searches, the wording cues, and items per tier;
- which shipped prompt version each family uses;
- default supervision levels.

Its version is the SHA-256 of its canonical bytes. The Supervisor (`BehaviourBundle`) and the runtime (`butler_runtime.runtime.behaviour`) produce identical bytes, and a test holds them to it.

The runtime runs `--bundle <file>` and refuses bytes that are not canonical, unknown fields, and prompt versions it does not ship. Without a bundle it runs its built-in default. Every response is stamped with the version it ran under, so every observation is version-scoped. Choosing and promoting a bundle is Butler.app's job, after approval (S7).

### Drafting

Drafting is deterministic: one rule per detector, no model call. Each candidate starts from the runtime's default bundle (the baseline) and must be runnable by the runtime, not only valid to the Supervisor.

| Pattern | Proposal | Class |
|---|---|---|
| Memory returned but not cited | One item fewer per tier | `bundle.low` |
| Procedural memory unused | Turn off procedural wording cues | `bundle.low` |
| Empty memory searches | Let chat read procedural memory | `bundle.low` |
| Retries and larger-model requests | Answer chat on the standard tier | `bundle.routing` |
| Failed calls, failed cards, stopped answers, refused tools | Investigate in the repository | `repo` (report only) |

Repo proposals are never staged or promoted in the app. New prompt text, tools and workflows go through a reviewed code change.

### The proposal lifecycle

States move only along legal transitions:
- proposed → awaiting_evaluation → evaluating;
- then awaiting_approval if the experiment passed, or blocked if it failed or was inconclusive;
- after approval: approved → staged → promoted → monitoring → accepted, or rolled back.
- memory lifecycle proposals (`memory.lifecycle`) are deterministic and need no experiment (AUTHORITY.md), so they go proposed → awaiting_approval directly. Bundle and repo proposals cannot skip that way.

The Supervisor can take a proposal as far as **awaiting approval**. Approving, rejecting a proposal that awaits approval, staging, promoting and rolling back are a person's, through Swift (S7). Every state change is a new revision, re-validated against the contract.

### Experiments

`supervisor.experiment.run` (and drafting, when the mode allows `run_experiments`) replays a versioned dataset (`evaluation/replay_v1.jsonl`) through the real runtime in-process. It uses the fake provider: no network, no keys, no product store.

Each case is run under the baseline bundle and then the candidate, and measured on:
- retrieval precision, recall, and whether the first tier searched was the right one;
- context items per turn;
- relative cost;
- the share of answers on a capable tier;
- errors.

A proposal **passes** only if a metric it targets improves and nothing else gets worse beyond its tolerance. A trade-off its rule names up front (the routing change costs more) is allowed, and stays visible in the record. A failing proposal is **blocked** and names the cases that got worse.

Every run stores a reproducibility manifest: runtime, Supervisor, dataset and evaluator versions, both bundle versions, and the case count.

The datasets the Supervisor is judged by are **protected**. `evaluation/manifest.sha256` lists their hashes (including the memory-loop scenarios in `evals/memory_loops.jsonl`), `butler-supervisor-datasets --check` runs in the verify gate, and only a reviewed human change can update them.

Memory lifecycle proposals (retiring, restructuring or promoting the Supervisor's own memory) come from the memory loops. See [MEMORY-LOOPS.md](MEMORY-LOOPS.md) (ADR-0027).

## 7. Governance: approval, promotion, monitoring and rollback (S7, shipped)

The Supervisor proposes and verifies. Only Butler.app decides and acts, and only with the person present.

### What the person sees

Settings → Supervisor lists the changes waiting for approval. Each one opens a review sheet showing:
- what Butler noticed;
- the exact change;
- the findings behind it, with their epistemic status and confidence;
- what the replay test showed, metric by metric;
- the risks and the rollback plan.

The person can **Approve**, **Reject** or **Ask for changes**, or close the sheet. A bundle change without a passing test cannot be approved, and repo proposals are never approved in the app.

The same card picks **what the Supervisor may do**, and explains the chosen mode under the picker:
- **review and suggest** (the default);
- **also test its suggestions** (`experiment`);
- **also undo approved changes that make answers worse** (`governed_improvement`).

When the Supervisor asks for a review (`host.approval.request`), the card shows a cue until the person opens a change. A change that is running stays listed, with **Undo**, even after the Supervisor is switched off.

### Approving

1. **Authentication.** Butler asks for Touch ID or the Mac password (LocalAuthentication).
2. **Signing.** It builds an `ApprovalDecision`: the proposal, its version and diff hash, the workspace, the decision, whole-second timestamps and a 24-hour expiry. It signs the canonical JSON with the Ed25519 key in its Keychain. The Supervisor holds only the public half, sent at `supervisor.hello`. `signing_key_id` is the SHA-256 of that public key.
3. **Verification.** The Supervisor (`supervisor.approval.record`) checks that:
   - the decision is about this exact proposal version and diff, in this workspace;
   - the key is the one announced at hello;
   - the signature verifies;
   - the decision is valid now and for no longer than the policy allows;
   - the proposal is waiting for a decision.

   It then moves the proposal: approved, rejected, or back to proposed when changes are asked for. Going back to proposed starts a new round with a new version, so the earlier round's experiments and decisions no longer count. An approval also keeps the guardrails the policy sets for its class at that moment (`approval_guardrails`).

   The approval, the guardrails and the move commit together or not at all.

A test signs in Swift and verifies with the real Python contract. It proves the canonical bytes are identical, including non-ASCII text, which is normalised to NFC before signing.

### Promoting a bundle

Before Touch ID is even asked for, Butler checks the proposal itself, because the Supervisor is not trusted:
- **The starting point is what really runs.** The runtime reports its bundle version at hello (`bundleVersion`). A proposal drafted against any other bundle is refused ("prepared for a different setup").
- **The change stays in its class.** `bundle.low` may change the retrieval plan and raise supervision levels (never lower them). `bundle.routing` may change a profile's tier and the tier table, using only models Butler already runs. `bundle.prompt_select` may choose among shipped prompt versions. Guardrails, the `supervise.*` profiles, output-token limits and the profile set are never part of a change (`SupervisorCandidateCheck.scopeProblem`; the Supervisor runs the same check, `application/scope.py`, when it drafts and when it records a promotion).
- **The candidate is exactly what the sheet shows.** Butler fetches the running bundle's and the candidate's canonical bytes (`supervisor.bundle.get`) and re-hashes them. It then rebuilds the candidate itself, applying the shown change operations to the running bundle (`SupervisorCandidateCheck`), and requires an exact match. It also recomputes the diff hash that the signature binds.

Only then does it ask for Touch ID, sign, and:
1. write the checked candidate to `~/Library/Application Support/Butler/Bundles/<version>.json` (owner-only), and the running bundle too when it came from a file;
2. restarts the runtime with `--bundle`;
3. records a `DeploymentRecord` (`supervisor.deployment.record`).

The Supervisor refuses a promotion without:
- the recorded approval;
- an experiment that passed for the same proposal version and diff;
- the approved candidate as the deployed version;
- the bundle actually active as the starting point;
- a change inside its class's scope.

Candidates are drafted from the bundle Butler runs now, so a second change builds on the first. While a promotion is still being monitored, no new bundle change is drafted.

If the restart or the record fails, Butler goes back to the previous bundle. It never runs a bundle the Supervisor has not recorded. The proposal moves approved → staged → promoted → monitoring, and the bundle survives a relaunch.

Memory lifecycle proposals need no test. Once approved, `supervisor.memory.apply` applies them through the memory loops ([MEMORY-LOOPS.md](MEMORY-LOOPS.md)) and they are accepted.

### Monitoring and rollback

After each ingest the Supervisor compares the turns since the promotion with the same number before it, against the guardrails fixed when the person approved (`approval_guardrails`; a later policy does not move them). Examples: error rate, p95 time to first token, cost per turn, retry rate. The Supervisor cannot change those guardrails.
- **No breach** over a full window (50 turns): the promotion is **accepted**.
- **Breach:** it is audited once. In `governed_improvement` mode the Supervisor asks Butler to roll back (`host.rollback.request`). Rollback was authorised with the approval, so it doesn't ask the person again. Butler restores the bundle it was running before the promotion (the built-in default, or the file it wrote itself), never a version the Supervisor names, restarts the runtime and records the rollback; the proposal is **rolled back**. A request that fails (Butler busy or restarting) is asked again on later checks until Butler accepts it.
- **Lower modes:** the breach is recorded, and the person can undo the change from the Supervisor card at any time.
- **With the Supervisor off:** **Undo** still restores the previous bundle at once. Butler reports the rollback when the Supervisor is back, and decides nothing new until it has. Only the latest promotion can be rolled back.

### Butler's own limits

Butler caps the Supervisor's model calls itself: at most `superviseCallsPerDay` (20) `host.model.generate` calls per UTC day, counted before each call and kept across relaunches (`SupervisorCallBudget`). After that the call is refused as `budget_exhausted`, whatever the Supervisor counted. The runtime refuses a bundle that names a model it doesn't ship with or changes a `supervise.*` profile.

## 8. The repository review and the command line (S8, shipped)

### Reviewing the repository

`butler-supervisor review` runs deterministic architecture checks over the repository. Every finding is written as a **proposal for a person**; the Supervisor has no write path to the repository, and nothing here changes it.

| Check | Finds |
|---|---|
| `prompt_edited_in_place` | A shipped prompt (`<family>-vN.md`) modified instead of a new `vN+1`, which would blur traces, bundles and experiments |
| `schema_without_fixtures` | A schema added or changed with no fixture change alongside |
| `adr_missing` / `adr_unindexed` | An ADR referenced but never written, or written but missing from the index (tests may cite made-up ADRs and are skipped) |
| `prompt_family_without_eval` | A shipped prompt family that no runtime eval exercises |
| `contract_drift` / `protected_dataset_drift` | Supervisor schemas or protected datasets out of step with their source |
| `eval_regression` | `supervisor_reflection` below its threshold |

It runs in two places, and is advisory in both:
- **Pre-push (opt-in).** `git config butler.supervisorReview true` makes `.githooks/pre-push` run the review on pushes to `main` that the branch policy already allowed. The report goes to `.butler-review/` (gitignored), and the hook prints the counts. It never changes whether the push goes through.
- **CI.** The `metacognition-review` job in `ci-main.yml` reviews each push or pull request against its base. It adds the report to the run summary and keeps it as an artifact for 30 days. It is read-only, `continue-on-error`, and not a dependency of the gate, so it never blocks `main`.

### The command line

`butler-supervisor` works on the developer store by default and on Butler.app's store with `--store app`. The app store is read-only from the command line.

| Command | What it does | App store |
|---|---|---|
| `status`, `doctor`, `audit-verify`, `export-ocel` | Health, integrity, the audit chain, the process log | Yes |
| `events [--limit N]` | Event counts by type and the latest events (shape only) | Yes |
| `findings` | Findings, latest revision, with sessions and epistemic status | Yes |
| `proposals [--status S]`, `proposal <id>` | Proposals, and one proposal with its experiments | Yes |
| `reflect <session>` | A deterministic reflection, with no model call | Refused |
| `experiment <proposal>` | Replay a bundle proposal against its baseline | Refused |
| `ingest`, `backup`, `restore` | Development and recovery | Refused |
| `review [--base REF] [--out DIR]` | The repository review above (no store needed) | n/a |

There is deliberately **no approve, promote or roll back** on the command line. Those happen only in Butler.app, after Touch ID (section 7). The memory-loop commands (`maintain`, `loops`, `check`) are described in [MEMORY-LOOPS.md](MEMORY-LOOPS.md).

## 9. Slice acceptance (S9, shipped)

`tests/test_acceptance.py` runs the whole loop through the real `butler-supervisor-serve` process. The test plays Butler.app: it speaks the stdio protocol, answers `host.model.generate` with the real runtime and the fake provider, and signs with a key only it holds. Nothing is seeded into the store directly.

1. **Observe:** two sessions where procedural questions find no memory; a duplicate delivery is ignored.
2. **Reflect, find:** a reflection per session through the runtime; the second substantiates the finding.
3. **Propose, experiment:** a `retrieval_update` ("let chat read procedural memory"); its replay improves recall with no regression.
4. **No approval, no promotion:** a promotion without a recorded approval, and an approval signed with another key, are refused.
5. **Approve, promote:** a signed approval; the deployment is recorded; the runtime built from the fetched bundle stamps its answers with the new version.
6. **Monitor, roll back:** errors rise after the promotion; the Supervisor asks for the rollback, Butler records it, and the proposal is rolled back.
7. **Audit, restore:** the audit chain verifies; a sealed backup restored into a fresh directory has the same rows and the same chain.

The Swift side of the same loop (`SupervisorGovernorTests`) runs against the real Supervisor process too, including Swift's own candidate check.

### What the reviews changed

Security, UX and architecture reviews ran on the slice. Their critical and high findings were fixed before acceptance:
- Swift checks the candidate and the starting bundle itself, and rolls back only to what it ran (section 7).
- One host call at a time: while the Supervisor waits on Butler, a reflection, prune or re-hello is refused as retryable, so no reply is lost.
- A failed rollback request is retried until Butler accepts it.
- The review sheet stays open through Touch ID and shows any failure in place; a cancelled Touch ID is not an error; every failure has plain words and a next step; benefits, the number of test cases and any regressions are shown; evidence uses plain labels.

### Known gaps, closed after S9

The reviews' medium findings were fixed in a later wave (`fix/supervisor-maintenance-gaps` for the memory items, then `feat/supervisor-known-gaps`):
- **Crash recovery.** `Store.unit_of_work` makes multi-record writes atomic: an approval with its move, a deployment with its moves, a memory apply with its acceptance, and a reflection with its findings and episode. An unexpected error answers `internal` (retryable) and the server keeps serving; only the method and the error class are logged. A store migrated by a newer build is refused with a clear reason and left untouched.
- **Stacked promotions.** Candidates start from the active bundle, and no bundle change is drafted while another is still being monitored.
- **Bundle scope.** Each class's scope, and `policy.json`'s `refusedChangeAreas`, are enforced when a proposal is drafted, when a promotion is recorded, and by Swift before signing. Tier choices are limited to shipped models (runtime) and models Butler already runs (Swift). `supervise.*` profiles are fixed, and supervision can only rise.
- **Swift-side limits.** `SupervisorCallBudget` caps `host.model.generate` per UTC day in Swift.
- **Binding.** A proposal's version rises with each review round, and every new approval signs its workspace. Memory amendments bind their text through a content-hash id, and `maintenance/apply.py` reuses the governance check with the TTL cap and requires `approved`.
- **UX.** Undo works with the Supervisor off; each autonomy mode is explained; `host.approval.request` raises a visible cue.
- **Docs.** ADR-0020 to ADR-0023 were revised to match the code. ADR-0022 and ADR-0023 carry implementation notes: guardrails are now fixed at approval (store revision 0004), and the normative, task-state and promoted-bundle procedural writers, and stale marking, are marked as not built.

Still open: the normative, task-state and promoted-bundle procedural memory writers, and marking memory stale when an inspected version changes (ADR-0023). Only the latest promotion can be rolled back.

New prompt text, agents and skills are never promoted in the app; they become repository proposals that a person reviews.

## 10. Running it

```sh
cd core/intelligence/supervisor
uv run --group dev pytest --cov            # package tests (80% gate)
uv run butler-supervisor-eval              # supervisor_reflection: detection, grounding, labels, privacy = 1.0
uv run butler-supervisor-datasets --check  # protected evaluation datasets match their manifest
uv run butler-supervisor status             # and doctor, audit-verify, backup, restore, ingest, export-ocel
cd core/macos && swift test --filter "Supervisor"   # factory, client, outbox, controller, reflection, real-process loops
```

The `butler-supervisor` CLI works on a separate **developer** store by default (`~/Library/Application Support/Butler/dev/Supervisor`, key in the Keychain item `com.metacogna.butler.dev` / `butler.supervisor.store.key`). `--store app` inspects the store Butler.app runs (`…/Butler/Supervisor`) **read-only**: the key comes from Butler's own Keychain item (`com.metacogna.butler` / `butler.supervisor.store`), so macOS asks you before the CLI may read it; the store is never created or migrated; its workspace is taken from the store once the key is proven; and `ingest`, `restore` and `backup` (which rotates files in Butler's directory) are refused. `status`, `doctor`, `audit-verify` and `export-ocel` work on both.
