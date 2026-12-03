<!-- Imported from plans/supervisor-strategic-dossier.md (v1.0, 2026-12-02). The text below the mapping is the
original, unchanged. Where it and a Butler ADR differ, the ADR wins. -->

# Butler mapping (read this first)

| Dossier concept | Butler realisation |
|---|---|
| Layer 1, object-level intelligence (§3) | `butler_runtime` worker profiles: chat, summarize, classify, extract, draft, critique, plan, reason |
| Layer 2, operational intelligence (§3) | `model_router` + `complexity` + `retrieval_plan` + supervision level, all driven by the active **behaviour bundle** (ADR-0022) |
| Layer 3, meta-intelligence (§3) | `butler_supervisor` (ADR-0020) |
| Sovereign supervisory data (§2, §12) | `supervisor.sqlite`, owned by `butler_supervisor`; never the product's `EncryptedStore` |
| Memory types (§7) | **Supervisor memory**: one `supervisor_memory` table with types episodic, semantic, procedural, normative, hypothesis, task_state and an epistemic status (ADR-0023). Separate from the person's **product memory** tiers (working, episodic, semantic, procedural) in `EncryptedStore` (ADR-0021) |
| Epistemic discipline (§5) | `epistemic_status` on findings and memory rows; `verified` needs a deterministic check or an eval run |
| Four operating modes (§9) | `AUTHORITY.md` and `policy.json` |
| Protected evaluation (§10) | `core/intelligence/evals/manifest.sha256`, checked by the verify gate |
| Deterministic spine (§11) | Ingestion, validation, state machines, signing and promotion are ordinary code with tests; the LLM only interprets bounded, shape-only evidence |
| LangGraph (§11) | Still not used (P6.4). Revisit for later-wave multi-auditor investigations |
| Governance and the human role (§14) | Swift `SupervisorGovernor`, Touch ID / Mac password, diff-hash-bound Ed25519 approvals |
| Strategic decisions (§18) | Answered in `CHARTER.md` §"Decisions on the dossier's open questions" |

---

# Butler Supervisor: Strategic Dossier

**Artifact:** `supervisor-dossier.md`\
**Version:** 1.0\
**Date:** 2 December 2026\
**Status:** Product and architecture rationale

## 1. Executive thesis

The Butler Supervisor is not simply another agent in the network. It is
a supervisory intelligence layer that observes how Butler works, forms
evidence-backed judgements about how well it works, and helps the system
improve in a controlled and explainable manner.

Its distinctive capability is not that it can say, "I have reflected on
my performance." Its capability is that it can connect operational
evidence to a diagnosis, a falsifiable improvement hypothesis, a
reproducible experiment, a governed decision and a measured outcome.

The design target is **observable, operational metacognition**. We can
create the appearance and useful functions of metacognition without
making claims about consciousness, subjective experience or an agent's
ability to introspect reliably.

> The Supervisor should be able to explain not only what Butler did, but
> why it believes the system behaved that way, what evidence supports
> that belief, what it would change, how it tested the change, and who
> authorised it.

## 2. The pivotal conceptual shift: sovereign supervisory data

The Supervisor needs its own data domain.

This is more than a separate folder or database. It is a clear
declaration of epistemic and operational ownership. The Supervisor's
authoritative records should be its own observations, evidence
references, reflections, findings, proposals, experiments, approval
decisions, deployment records and post-change measurements.

### What sovereign data means

1.  **Independent source of truth:** The Supervisor's records do not
    live as incidental fields inside agent conversations or
    general-purpose memory.
2.  **Domain separation:** Supervisory data is distinct from product
    memory, customer memory, developer working notes and raw telemetry.
3.  **Explicit ownership:** The Supervisor owns the lifecycle of its own
    records, while human governance owns the authority to approve
    consequential changes.
4.  **Provenance:** Every conclusion points to the evidence and versions
    from which it was derived.
5.  **Versioned interpretation:** A later reflection can correct or
    supersede an earlier one without erasing history.
6.  **Controlled access:** Sovereignty is not a licence for unrestricted
    access to every data source.
7.  **Portability and recoverability:** The supervisory record can be
    backed up, restored, inspected and exported in a documented format.
8.  **Auditability:** Every important read, write, approval, transition
    and deployment can be reconstructed.

### Sovereignty is not sovereignty over Butler

A critical distinction: the Supervisor owns its *record of
understanding*, not the right to redefine the rules under which Butler
operates.

It must not be able to grant itself access, weaken approval rules, alter
protected evaluation expectations, erase audit history or promote its
own proposals. The governance system must remain outside the
Supervisor's unilateral control.

This avoids a dangerous circularity: an agent deciding that its own
safeguards are inefficient and then removing them.

## 3. The three layers of intelligence

The architecture should distinguish three kinds of work.

### Layer 1: Object-level intelligence

This is Butler doing the user's work: - understanding a request; -
retrieving relevant context; - planning a goal; - invoking agents and
tools; - producing an outcome; - managing workflow state.

### Layer 2: Operational intelligence

This is Butler managing how the work is performed: - selecting agents
and skills; - deciding what context to retrieve; - coordinating
handoffs; - handling retries and failures; - tracking cost, latency and
completion; - deciding when to ask for human input.

### Layer 3: Meta-intelligence

This is the Supervisor examining the first two layers: - Was the chosen
plan appropriate? - Was relevant context missing or irrelevant context
retrieved? - Did the agent have the right capability? - Did the skill
help or obstruct? - Was the handoff necessary? - Did the system repeat a
known failure? - Did a previous change improve outcomes? - What should
be investigated or improved next?

These layers should not collapse into one agent prompt. They have
different objectives, data, authority and evaluation requirements.

## 4. The improvement loop

The Supervisor's core operating loop is:

**Observe → Reflect → Diagnose → Hypothesise → Design → Experiment →
Compare → Govern → Promote → Monitor.**

Each stage has a distinct output.

  -----------------------------------------------------------------------
  Stage                   Question                Output
  ----------------------- ----------------------- -----------------------
  Observe                 What actually happened? Events and evidence

  Reflect                 What patterns or        Structured reflection
                          outcomes are visible?   

  Diagnose                What system condition   Finding
                          may explain them?       

  Hypothesise             What change might       Improvement hypothesis
                          improve the condition?  

  Design                  What exact change would Candidate diff and
                          test it?                evaluation plan

  Experiment              Does it work in         Reproducible experiment
                          isolation?              

  Compare                 Is it better than the   Comparative result
                          baseline?               

  Govern                  Is the change           Human approval decision
                          acceptable and          
                          authorised?             

  Promote                 Can the exact approved  Deployment record
                          change be deployed      
                          safely?                 

  Monitor                 Did the expected        Outcome measurement
                          improvement occur       
                          without unacceptable    
                          regressions?            
  -----------------------------------------------------------------------

The loop is only as strong as its evidence and its ability to detect
when it is wrong.

## 5. Metacognition as an engineering property

Human metacognition is often described as monitoring and regulating
one's own thinking. In Butler, the useful engineering analogue is a
system that:

-   monitors its own execution;
-   estimates uncertainty and limitations;
-   evaluates the quality of its outputs;
-   compares results against explicit expectations;
-   identifies recurring error patterns;
-   selects corrective strategies;
-   tests whether those strategies work;
-   updates its operational recommendations based on measured outcomes.

Do not make the Supervisor merely ask an LLM, "How did you do?" That
produces fluent introspection, not reliable system knowledge.

Instead, construct a structured reflection from: - execution traces; -
tool results and failures; - memory retrieval records; - agent and skill
versions; - user corrections; - workflow outcomes; - independent
evaluations; - previous improvement history.

The LLM may help interpret the evidence. Deterministic code should
collect, scope, validate, link and persist it.

### Epistemic discipline

The Supervisor must keep these categories separate:

-   **Observed:** directly recorded in a trace or system event.
-   **Inferred:** a plausible interpretation of one or more
    observations.
-   **Hypothesis:** a proposed explanation or potential intervention not
    yet validated.
-   **Verified:** independently supported by defined evidence or tests.
-   **Decision:** an authorised choice made by a responsible actor.

A confidence score does not turn an inference into a fact. A model's
confident language is not evidence.

## 6. Why the Supervisor should not be one monolithic agent

A single Supervisor prompt that tries to inspect everything will become
difficult to reason about, expensive to evaluate and prone to
confirmation bias.

Use a coordinating Supervisor with bounded specialist auditors:

-   **Memory Auditor:** examines memory quality, duplication,
    contradiction, staleness, provenance and retrieval performance.
-   **Agent Auditor:** examines capability boundaries, task success,
    routing, handoffs, reliability and cost.
-   **Skill Auditor:** examines skill coverage, triggering, usefulness,
    duplication and failure patterns.
-   **Architecture Auditor:** examines contracts, ADR drift, dependency
    boundaries, implementation reality and technical debt.
-   **Evaluation Engineer:** supplies reproducible measurements and
    regression evidence.
-   **Improvement Planner:** translates substantiated findings into
    candidate interventions.

The auditors should not be able to promote their own recommendations. A
specialist is an evidence-producing function, not an authority-bearing
actor.

Independent review matters. The agent that proposes a change should not
be the only agent that evaluates it.

## 7. Memory is not one undifferentiated bucket

The Supervisor should reason about memory as a collection of distinct
knowledge types and lifecycles.

  -----------------------------------------------------------------------
  Memory type             Meaning                 Supervisory concern
  ----------------------- ----------------------- -----------------------
  Episodic                A particular event or   Completeness,
                          experience              duplication, retention

  Semantic                General knowledge or    Evidence, confidence,
                          established facts       contradiction,
                                                  freshness

  Procedural              Reusable method or      Effectiveness,
                          skill                   versioning,
                                                  applicability

  Normative               Accepted rules,         Authority, provenance,
                          constraints and         supersession
                          decisions               

  Hypothesis              A candidate explanation Uncertainty,
                          or unverified idea      testability, expiry

  Task state              Temporary execution     Freshness,
                          checkpoint              resumability, cleanup
  -----------------------------------------------------------------------

These are logical categories, not a mandate for six separate databases.

The Supervisor should detect when a memory is in the wrong category. For
example: - a one-off observation should not automatically become a
permanent semantic fact; - a speculative interpretation should not be
promoted into a normative rule; - a successful task trace should not
automatically become a reusable skill; - a user correction may be
evidence of a specific failure without being a universal preference.

### Memory improvement must be proposal-driven

The Supervisor can identify candidate merges, stale records, missing
links or retrieval changes. It should preserve source records and
propose a versioned transformation. It should not silently rewrite
canonical memory.

## 8. Agents and skills are governed capabilities

An agent is not merely a prompt with a name. It is a bounded capability
with: - a purpose; - allowed inputs and outputs; - tool permissions; -
domain expertise; - constraints; - escalation rules; - evaluation
criteria; - ownership and version history.

A skill is not merely a text file. It is an operational procedure
with: - a trigger condition; - prerequisites; - expected outputs; -
dependencies; - failure modes; - verification steps; - version and
provenance.

The Supervisor should evaluate actual capability and performance rather
than infer quality from names, descriptions or token count.

It may discover that two agents overlap, that one skill is never
invoked, or that a capability gap causes repeated delegation. These are
findings to validate, not automatic grounds to delete or create
components.

## 9. Controlled self-improvement, not uncontrolled self-modification

The key distinction is between learning that a change might help and
having authority to apply it.

### Four operating modes

  -----------------------------------------------------------------------
  Mode                    Allowed behaviour       Forbidden behaviour
  ----------------------- ----------------------- -----------------------
  Observe                 Collect and inspect     Modify system behaviour
                          authorised telemetry    

  Reflect                 Produce reflections and Treat inference as fact
                          findings                

  Experiment              Run isolated candidate  Write to production or
                          changes                 live user state

  Governed Improvement    Prepare and execute an  Self-approve, change
                          explicitly approved     policy or bypass gates
                          change                  
  -----------------------------------------------------------------------

This is not an argument against autonomy. It is an argument for placing
autonomy where it can be made reliable.

The Supervisor should be highly autonomous in discovering and testing
ideas, but constrained at the point where an experiment becomes a
lasting change to the user's system.

### A proposal is a first-class object

Every improvement proposal should include: - the problem being
addressed; - evidence and affected components; - current baseline
versions; - exact proposed change or diff; - expected benefit and
risk; - confidence and uncertainty; - evaluation plan; - rollback
plan; - lifecycle state; - approval and deployment history.

A proposal without a baseline, evidence or test plan is an idea, not an
engineering change.

## 10. Evaluation must be protected from the system being evaluated

A self-improving system can accidentally optimise its own score by
weakening the test.

Therefore: - golden evaluation sets are protected assets; - expected
outcomes and critical safety assertions have explicit owners; - the
Supervisor cannot edit evaluation expectations to make a candidate
pass; - candidate and baseline run on the same versioned dataset; -
evaluators should be independent of the proposer where practical; -
changes to evaluation definitions require human review and their own
change history; - results include failures and examples, not only
aggregate scores.

Use a portfolio of measures: - task completion and output quality; -
factuality and evidence grounding; - retrieval precision/recall; - agent
routing and handoff efficiency; - reliability and recovery; - latency
and cost; - privacy and safety; - regression rate; - human correction
burden.

No single scalar score captures the health of a complex agent system.

## 11. The architecture: deterministic spine, probabilistic interpretation

The Supervisor should be built around a deterministic application layer
with LLM-assisted interpretation where it adds value.

### Deterministic responsibilities

-   event ingestion and idempotency;
-   schema validation;
-   identity and access control;
-   evidence references and hashing;
-   state transitions;
-   version comparisons;
-   experiment execution controls;
-   approval enforcement;
-   promotion and rollback;
-   audit persistence.

### LLM-assisted responsibilities

-   summarising bounded evidence bundles;
-   identifying possible patterns;
-   generating candidate explanations;
-   proposing diagnostic questions;
-   drafting improvement alternatives;
-   explaining experiment results;
-   preparing human-readable reports.

The LLM should not own canonical state or make authoritative permission
decisions.

LangGraph can orchestrate long-running investigations, parallel auditors
and resumable multi-step analysis. It should not be the database, policy
engine or sole workflow state authority. Keep core lifecycle transitions
in ordinary application services with deterministic tests.

## 12. Sovereign data architecture

Suggested initial package:

``` text
core/intelligence/supervisor/
  domain/
    events.py
    evidence.py
    reflections.py
    findings.py
    proposals.py
    experiments.py
    approvals.py
    deployments.py
    audit.py
  application/
    observe.py
    reflect.py
    diagnose.py
    propose.py
    experiment.py
    govern.py
    promote.py
    monitor.py
  auditors/
    memory.py
    agents.py
    skills.py
    architecture.py
  storage/
    database.py
    repositories/
    migrations/
  ingestion/
    adapters/
    redaction.py
    outbox.py
  evaluation/
    datasets/
    evaluators/
    metrics.py
  governance/
    policy.py
    identity.py
    approvals.py
  api/
  cli/
  tests/
```

Suggested data stores for the first version:

-   SQLite + FTS5 as the local-first authoritative store.
-   Versioned JSON Schema and Pydantic contracts in source control.
-   Git commit references and content hashes for code/config artefacts.
-   File/object storage for larger evidence bundles, with
    access-controlled references.
-   Optional LangSmith traces for observability, not as the canonical
    supervisory database.

Avoid adding a graph database or vector database until real query
patterns demonstrate the need. Relational links and FTS5 are likely
sufficient for the first supervisory loop.

### Core entities

-   `SupervisorEvent`: what happened.
-   `EvidenceRecord`: where a claim's support can be inspected.
-   `Reflection`: structured interpretation of a bounded experience.
-   `Finding`: a diagnosed condition.
-   `ImprovementProposal`: a candidate change.
-   `ExperimentRun`: measured candidate-versus-baseline result.
-   `ApprovalDecision`: a human decision about an exact proposal version
    and diff.
-   `DeploymentRecord`: what was staged or promoted.
-   `AuditEvent`: who did what, when, why and with what result.

### Important relationships

``` text
SupervisorEvent ──produces──> EvidenceRecord
EvidenceRecord ──supports──> Reflection
EvidenceRecord ──supports──> Finding
Finding ──motivates──> ImprovementProposal
ImprovementProposal ──tested_by──> ExperimentRun
ImprovementProposal ──decided_by──> ApprovalDecision
ImprovementProposal ──deployed_as──> DeploymentRecord
DeploymentRecord ──measured_by──> post-change events and evaluations
All consequential actions ──recorded_in──> AuditEvent
```

The Supervisor should preserve both the evidence and the chain of
interpretation. This makes it possible to revisit not only what it
concluded, but how it reached that conclusion.

## 13. The role of provenance and versioning

Without versioned context, the Supervisor can make invalid comparisons.

For every audit and experiment, record relevant versions: - Butler
application commit; - agent definitions; - skill definitions; - prompt
templates; - workflow/blueprint definitions; - memory schema and
retrieval configuration; - model provider and model identifier; - tool
versions; - dataset and evaluator versions; - runtime environment.

When a component changes, earlier findings should remain attached to the
version they inspected. A report about an old agent prompt should not be
represented as a claim about the current one.

Use immutable snapshots or hashes for important configurations. Keep
source artefacts in Git where appropriate and reference their exact
commit.

## 14. Governance and the human role

Human governance should not be a final approval button bolted onto the
end. It is part of the system's design.

Humans define: - acceptable risk; - data access boundaries; - protected
evaluation criteria; - approval classes; - operating budgets; - policy
and constitutional constraints; - which system changes are reversible; -
which changes require multiple reviewers.

The Supervisor contributes: - evidence; - diagnosis; - alternatives; -
predicted benefits and risks; - experiment results; - monitoring
recommendations.

The human decision-maker retains authority over consequential changes.

Approvals must be bound to an exact proposal version and diff hash. If
the proposal changes after approval, the approval is stale and must be
repeated.

## 15. Security and failure modes to design against

  -----------------------------------------------------------------------
  Failure mode                        Design response
  ----------------------------------- -----------------------------------
  Supervisor invents a diagnosis      Evidence references, epistemic
                                      labels, independent validation

  Agent report contains prompt        Treat all content as untrusted
  injection                           data; isolate instructions from
                                      evidence

  Supervisor reads unrelated customer Domain-scoped access, redaction,
  data                                purpose limitation

  Event stream is incomplete          Ingestion health checks, outbox,
                                      missing-stream alerts

  Duplicate events inflate metrics    Idempotency keys and unique
                                      constraints

  Candidate overfits evaluation       Dataset diversity, holdouts,
  fixtures                            historical replay and human review

  Golden set is weakened              Protected ownership and immutable
                                      versions

  Proposal is changed after approval  Diff-hash binding and stale
                                      approval rejection

  Supervisor approves itself          Separate identity and capability
                                      boundary

  Rollback fails                      Tested restore/rollback and staged
                                      deployment

  Auditor has a conflict of interest  Independent evaluator and reviewer

  Excessive reflection increases cost Trigger thresholds, sampling and
                                      budgets

  Old conclusions persist after code  Version-scoped findings and
  changes                             supersession

  Sovereign store is corrupted or     Encrypted backups, integrity checks
  lost                                and restore drills
  -----------------------------------------------------------------------

## 16. What success should feel like

A user or operator should experience the Supervisor as a system that
steadily becomes more dependable, not one that constantly announces that
it is learning.

Examples of meaningful moments:

### Example A: Repeated failure becomes a useful skill

Butler repeatedly mishandles a class of browser workflow. The Supervisor
detects the pattern across versioned traces, identifies the missing
verification step, drafts a skill update, tests it against historical
cases, reports the regression results and requests approval.

### Example B: Memory becomes more useful

The Memory Auditor finds that a frequently retrieved memory is stale and
conflicts with a newer verified decision. It traces both records,
proposes a supersession relationship and retrieval adjustment, then
tests whether the corrected context improves relevant task results.

### Example C: Agent boundaries improve

The Agent Auditor finds that two agents repeatedly perform overlapping
research and synthesis work. It tests a revised routing policy on
historical tasks and reports whether handoffs, latency and quality
improve.

### Example D: Butler can explain a regression

After a release, workflow completion drops. The Supervisor connects the
change to a specific skill or prompt version, identifies affected task
classes and proposes a rollback or corrective experiment.

These are not claims that the system has inner awareness. They are
demonstrations of useful monitoring, diagnosis and adaptive governance.

## 17. Recommended implementation philosophy

### Start small, build the spine first

The first release should not attempt all auditors, all forms of memory
and autonomous improvement.

Build one vertical slice:

1.  Capture a small set of high-value operational events.
2.  Persist them in the Supervisor's own store.
3.  Create an evidence-linked session reflection.
4.  Convert one known recurring issue into a finding.
5.  Create an improvement proposal with a baseline and evaluation plan.
6.  Run a controlled experiment.
7.  Demonstrate that the Supervisor cannot approve or promote its own
    proposal.
8.  Produce a human-readable audit trail.

This validates the core architecture before multiplying agents and
complexity.

### Prefer measured capability over theatrical autonomy

A Supervisor that can reliably identify one recurring failure, prove it
with evidence and test a fix is more valuable than a swarm of agents
that continuously debate their own intelligence.

The system should earn greater autonomy through demonstrated
reliability, not assume it through architecture.

## 18. Strategic decisions to settle early

1.  **Sovereign data boundary:** Which event classes and artefacts may
    the Supervisor ingest, and which are prohibited?
2.  **Deployment topology:** Is the first Supervisor local to one Butler
    installation, or shared across multiple installations?
3.  **Identity:** How is a human reviewer authenticated, and how are
    service identities separated?
4.  **Data retention:** Which evidence is retained, summarised, expired
    or deleted?
5.  **Storage encryption:** What protects the sovereign store and its
    backups?
6.  **Experiment isolation:** How are candidate runs prevented from
    reaching production credentials and live user data?
7.  **Evaluation ownership:** Who controls golden sets and expected
    outcomes?
8.  **Approval classes:** Which changes require one reviewer, multiple
    reviewers or a formal release?
9.  **Observability:** Which traces are canonical in Butler's own store
    versus optional external telemetry?
10. **Autonomy progression:** What measured evidence is required before
    enabling each operating mode?

## 19. Final perspective

The Supervisor is the mechanism by which Butler can become better at
being Butler.

But its deepest architectural value is not self-modification. It is
**institutional memory for the system itself**: a durable account of
what happened, what was learned, which changes were attempted, who
authorised them and what consequences followed.

That creates continuity across sessions, agents, releases and
architectural generations. It also makes improvement accountable.

The governing maxim:

> Let the Supervisor question everything about Butler's performance,
> test its own assumptions and propose ambitious improvements. Do not
> let it become the sole authority over the evidence, rules or
> consequences by which it judges itself.
