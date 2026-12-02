<!-- Imported from plans/supervisor-agent-tasks.md (v1.0, 2026-12-02). The text below the mapping is the
original, unchanged; Butler-specific decisions live in the mapping and in CHARTER.md / ADR-0020..0023. -->

# Butler mapping (read this first)

This task decomposition is implemented as **phase P8** of `docs/llm-steps.md`, in build phases S0–S9.
The first build is the vertical slice from §9; everything else is a later wave.

| Task IDs here | Build phase | Butler realisation |
|---|---|---|
| P0.1–P0.5 | S0 | `CHARTER.md`, `AUTHORITY.md`, `THREAT-MODEL.md`, `DATA-CLASSIFICATION.md`, `OWNERSHIP.md`, `policy.json` |
| P0.6 | S0 | ADR-0020 (sovereign service and store), ADR-0021 (per-turn supervision, card, lessons), ADR-0022 (behaviour bundles, approval, promotion, rollback), ADR-0023 (supervisor memory hierarchy) |
| P1.1–P1.6 | S2 | `core/intelligence/supervisor/` (`butler_supervisor`): SQLite + FTS5, SQLAlchemy 2, Alembic, AES-GCM-sealed evidence, append-only hash-chained audit, backup/restore/doctor |
| P1.7 | S7 | Approvals are Ed25519 signatures made only by Swift after Touch ID / Mac password; the Supervisor holds only the public key |
| P1.3, P2.2, P5.2 | S1 | `shared/schemas/supervisor/*.schema.json` exported from Pydantic, with parity tests and Swift mirrors |
| P2.1, P2.3–P2.6 | S4 | Swift `SupervisorOutbox` → stdio `supervisor.ingest`; allow-list redaction (shape-only payloads); health report |
| P3.1–P3.6 | S5 | Session reflection through `host.model.generate` (the Supervisor never holds provider keys); epistemic labels; finding lifecycle; `supervisor_reflection` eval |
| P4.4 (subset) | S8 | `butler-supervisor audit architecture` from an opt-in pre-push hook and a read-only CI job |
| P4.1–P4.3, P4.5 | later wave | Memory auditor (Butler's product memory lifecycle), agent auditor (worker profiles and routing), skill auditor (tools and routines) |
| P5.1–P5.6 | S6 | Proposal lifecycle; bundle-level proposals promotable in-app, repo-level proposals (new prompt text, agents, skills) are reports only |
| P6.1–P6.4, P6.6–P6.7 | S6 | Baseline vs candidate **behaviour bundle** replay through in-process `IntelligenceService` + FakeProvider; protected `evals/manifest.sha256` |
| P6.5 | later wave | Independent, blinded evaluators; real-provider replay |
| P7.1–P7.7 | S7 | Swift `SupervisorGovernor`: review sheet, LocalAuthentication, signing, promotion, pre-authorised rollback, audit |
| P8.1, P8.2 (subset), P8.5 (subset) | S5, S8, S9 | Session-end and threshold triggers; CLI without approve/promote; end-to-end acceptance test |
| P8.3, P8.4, P8.6 | later wave | Dashboard, SLOs and budgets, observe-only pilot |

**Butler-specific constraints that refine this document:**
- "Agents", "skills", "prompts" and "workflows" mean Butler's **in-app** AI: worker profiles (`butler_runtime`), tools and routines, versioned prompts, routing and retrieval. The Claude Code development agents are out of scope (they belong to `engineering-intelligence`, which the Supervisor never touches; ADR-0016).
- "Production promotion" means activating an approved **behaviour bundle** in Butler.app. New prompt text, agents and skills ship through the repo, not in-app.
- "Authenticated human identity" means the person at the Mac, via LocalAuthentication.
- The Supervisor never reads the person's product memory; it receives shape-only events.

---

# Butler Supervisor Agent: Task Decomposition

**Artifact:** `supervisor-agent-tasks.md`\
**Version:** 1.0\
**Date:** 2 December 2026\
**Status:** Proposed implementation plan\
**Parent initiative:** Butler Meta-Intelligence Supervisor

## 1. Mission and governing principles

Build a Supervisor that observes Butler's operation, evaluates its
performance, diagnoses weaknesses, proposes evidence-backed
improvements, and runs controlled experiments. It must not silently
rewrite its own authority, production memory, agent definitions, skills,
prompts, workflows, evaluation criteria, or architecture.

The Supervisor has **sovereign data**: a distinct, governed data domain
that it owns as the authoritative record of its observations,
reflections, evidence, proposals, experiments, approvals, decisions, and
improvement history. Sovereign means independent ownership and control,
not unrestricted access or permission to mutate every Butler subsystem.

### Non-negotiable principles

1.  **Observe broadly, access narrowly.** Collect only the telemetry
    needed for an explicit supervisory purpose; enforce domain
    boundaries and redaction.
2.  **Evidence before conclusions.** Every material finding and proposal
    links to source events, versions, evaluation runs, or reproducible
    observations.
3.  **Separate fact, inference, hypothesis and decision.** Never present
    a model-generated interpretation as an observed fact.
4.  **Autonomy is tiered.** The Supervisor may analyse and recommend
    autonomously; experiments run in isolated environments; production
    promotion requires authenticated approval.
5.  **The Supervisor cannot rewrite its constitution.** It cannot modify
    its own permissions, approval rules, protected evaluation sets,
    audit retention, or governance policy.
6.  **Immutable history.** Corrections supersede records; they do not
    erase the audit trail.
7.  **Reproducibility.** A proposal can be reconstructed from its
    evidence, baseline versions, experiment configuration and evaluation
    dataset versions.
8.  **Rollback is designed before promotion.** Every production change
    has a recovery plan and observable success criteria.
9.  **No single-model self-validation.** Critical changes are checked by
    deterministic tests, independent evaluators and human review.
10. **User/product data is not engineering memory.** Domain separation
    is enforced in storage, retrieval, access control and exports.

## 2. Scope and exclusions

### In scope

-   System observation and event ingestion.
-   Session, workflow and system-level reflection.
-   Memory quality and retrieval diagnostics.
-   Agent capability, routing and handoff diagnostics.
-   Skill quality, coverage and duplication diagnostics.
-   Prompt, workflow, contract and architecture conformance checks.
-   Improvement proposal lifecycle.
-   Isolated baseline-versus-candidate experiments.
-   Human approval, staged rollout, monitoring and rollback.
-   Supervisor-owned sovereign data, schemas, migrations, backup and
    audit.

### Explicitly out of scope for the first release

-   Unrestricted self-modification.
-   Autonomous production promotion.
-   Autonomous changes to governance policy or approval thresholds.
-   Training foundation models.
-   A universal graph database or vector database before measured need.
-   Collecting raw customer conversations by default.
-   Allowing agents to edit golden evaluation datasets or expected
    outcomes.
-   Treating LLM introspection as proof of consciousness or genuine
    subjective metacognition.

## 3. Delivery structure

The initiative is divided into parent work packages (P0--P8). Each
parent has child tasks, deliverables, dependencies and exit criteria.
Tasks should be issued to specialist agents only after ownership
boundaries and interfaces are agreed.

### Suggested specialist roles

  -----------------------------------------------------------------------
  Role                    Primary responsibility  Write authority
  ----------------------- ----------------------- -----------------------
  Supervisor Architect    Domain boundaries,      Architecture proposals
                          contracts, architecture only
                          and ADRs                

  Observation Engineer    Event contracts,        Observation subsystem
                          ingestion, redaction    
                          and correlation         

  Reflection Engineer     Reflection pipelines    Reflection subsystem
                          and evidence extraction 

  Memory Auditor          Memory quality,         Findings/proposals only
                          provenance, retrieval   
                          and lifecycle audits    

  Agent Auditor           Agent capability,       Findings/proposals only
                          routing and handoff     
                          analysis                

  Skill Auditor           Skill inventory,        Findings/proposals only
                          quality, coverage and   
                          lifecycle analysis      

  Evaluation Engineer     Datasets, baselines,    Evaluation
                          metrics and experiment  infrastructure;
                          harness                 golden-set changes
                                                  require human approval

  Governance/Security     Threat model, access    Read-only review;
  Reviewer                controls, approvals,    policy changes require
                          audit and privacy       human approval

  UX/Operations Reviewer  Review surfaces,        Read-only review
                          operator workflows,     
                          monitoring and recovery 
  -----------------------------------------------------------------------

The primary Supervisor orchestrator coordinates these roles. A
specialist's output is a signed or attributable finding, not a
production change.

------------------------------------------------------------------------

## P0. Establish the Supervisor's constitution and boundaries

**Outcome:** A reviewed, enforceable definition of what the Supervisor
is, what data it owns, and what it may do.

### Child tasks

-   [ ] **P0.1 Define the Supervisor charter**
    -   Write mission, non-goals, operating modes and prohibited
        actions.
    -   Define what "sovereign data" means operationally.
    -   Define the boundary between supervisory data and product/user
        memory.
    -   Deliverable: `docs/supervisor/CHARTER.md`.
-   [ ] **P0.2 Define authority levels**
    -   Specify Observe, Reflect, Experiment and Governed Improvement
        modes.
    -   Map each mode to allowed read/write operations.
    -   Define approval requirements by change class and impact.
    -   Deliverable: authority matrix and policy tests.
-   [ ] **P0.3 Define trust boundaries and threat model**
    -   Identify untrusted inputs: prompts, tool outputs, agent reports,
        user content, external documents and model-generated findings.
    -   Threat-model prompt injection, privilege escalation, data
        exfiltration, event forgery, poisoned evaluations and
        self-approval.
    -   Deliverable: threat model and mitigations.
-   [ ] **P0.4 Define system domains and data classification**
    -   Classify supervisory telemetry, engineering artefacts, product
        memory, customer data, credentials and evaluation data.
    -   Define permitted joins and prohibited data flows.
    -   Deliverable: data classification matrix.
-   [ ] **P0.5 Define canonical ownership**
    -   Assign owners for event contracts, memory contracts, skills,
        agents, prompts, workflows, evaluation sets and approval
        policies.
    -   Identify source-of-truth repositories and version identifiers.
    -   Deliverable: ownership register.
-   [ ] **P0.6 Record architecture decisions**
    -   Decide local-first storage and initial database.
    -   Decide event transport and outbox strategy.
    -   Decide identity and approval mechanism.
    -   Decide whether/where LangGraph is justified.
    -   Deliverable: ADRs with alternatives and consequences.

**Dependencies:** Existing Butler repository and architecture
inventory.\
**Exit criteria:** Charter, authority matrix, threat model, data
classification and ownership register reviewed. No implementation may
proceed on ambiguous write authority.

## P1. Build sovereign supervisory data foundations

**Outcome:** The Supervisor has a distinct, durable, queryable and
auditable data store.

### Child tasks

-   [ ] **P1.1 Create the sovereign data package**
    -   Proposed package: `core/intelligence/supervisor/`.
    -   Separate domain modules from provider adapters and UI.
    -   Deliverable: package skeleton and dependency boundaries.
-   [ ] **P1.2 Establish storage**
    -   Start with SQLite + FTS5 for a local-first single-user
        deployment unless concurrency or scale measurements justify
        another store.
    -   Use SQLAlchemy 2 and Alembic (or an equivalent migration
        discipline).
    -   Enable foreign keys, WAL where appropriate, integrity checks and
        bounded transactions.
    -   Encrypt sensitive records at rest using an appropriate encrypted
        database or encrypted volume/key-management design.
    -   Deliverable: database bootstrap, migration runner and repository
        layer.
-   [ ] **P1.3 Implement supervisory data model**
    -   Implement events, reflections, findings, evidence, proposals,
        experiments, approvals, deployments, metrics and audit events.
    -   Add explicit tenant/workspace/domain scope even if initial
        deployment has one owner.
    -   Deliverable: Pydantic v2 models and relational schema.
-   [ ] **P1.4 Implement provenance and version references**
    -   Capture source event IDs, repository commit,
        agent/skill/prompt/workflow versions, dataset versions and
        evaluation run IDs.
    -   Store content hashes for immutable artefacts where appropriate.
    -   Deliverable: provenance service.
-   [ ] **P1.5 Implement append-only audit**
    -   Record actor, action, target, timestamp, correlation ID, reason
        and outcome.
    -   Prevent ordinary application roles from updating/deleting audit
        rows.
    -   Define retention, export and integrity verification.
    -   Deliverable: audit repository and verification command.
-   [ ] **P1.6 Implement backup and restore**
    -   Define encrypted backup, rotation, restore verification and
        recovery point objectives.
    -   Test restore into a clean environment.
    -   Deliverable: `supervisor backup`, `supervisor restore`,
        `supervisor doctor`.
-   [ ] **P1.7 Implement access control**
    -   Separate read, append, propose, approve, stage and promote
        capabilities.
    -   Bind approvals to authenticated human identities.
    -   Ensure the Supervisor cannot grant itself capabilities.
    -   Deliverable: policy enforcement service and negative tests.

**Dependencies:** P0.\
**Exit criteria:** Schema migrations are reproducible; backups restore;
access-control tests prove the Supervisor cannot approve or promote its
own proposal; audit events are attributable.

## P2. Instrument Butler and ingest observations

**Outcome:** The Supervisor can observe system behaviour through
reliable, privacy-aware events.

### Child tasks

-   [ ] **P2.1 Define event taxonomy**
    -   Include session, user correction, task, workflow, agent
        invocation, handoff, tool call, memory retrieval/write, skill
        use, failure, evaluation, approval and deployment events.
    -   Distinguish event time from ingestion time.
    -   Deliverable: versioned event catalogue.
-   [ ] **P2.2 Define event envelope**
    -   Include event ID, event type, schema version, occurred/recorded
        timestamps, actor, subject, scope, correlation/causation IDs,
        source version, sensitivity and payload reference.
    -   Deliverable: `SupervisorEvent` schema.
-   [ ] **P2.3 Add instrumentation adapters**
    -   Instrument orchestration, agent execution, tools, memory
        operations, workflow engine and evaluation runner.
    -   Keep instrumentation non-blocking and avoid leaking secrets into
        logs.
    -   Deliverable: adapters and integration tests.
-   [ ] **P2.4 Implement reliable ingestion**
    -   Use an outbox or durable queue to avoid losing events between
        execution and persistence.
    -   Make ingestion idempotent.
    -   Handle duplicate, late, malformed and out-of-order events.
    -   Deliverable: ingestion worker and dead-letter handling.
-   [ ] **P2.5 Implement privacy controls**
    -   Redact secrets and minimise personal/customer content before
        persistence.
    -   Store references or summaries instead of raw content where
        possible.
    -   Add sensitivity labels, retention rules and
        deletion/subject-rights workflows where required.
    -   Deliverable: redaction and retention policies with tests.
-   [ ] **P2.6 Build event quality monitoring**
    -   Measure schema validity, event loss, duplicate rate, ingestion
        lag and redaction failures.
    -   Alert on missing critical event streams.
    -   Deliverable: ingestion health report.

**Dependencies:** P1 data model and P0 classification.\
**Exit criteria:** Event ingestion is idempotent, observable and
privacy-tested; critical workflows produce complete event trails.

## P3. Implement reflection and evidence-backed findings

**Outcome:** The Supervisor can produce useful, traceable reflections
without confusing inference with fact.

### Child tasks

-   [ ] **P3.1 Define reflection levels**
    -   Session reflection: what happened in one bounded interaction.
    -   Workflow reflection: what helped or obstructed a goal across
        steps.
    -   System reflection: recurring patterns across multiple
        sessions/workflows.
    -   Deliverable: reflection contracts and templates.
-   [ ] **P3.2 Build deterministic reflection preparation**
    -   Select events by scope and time window.
    -   Remove duplicates and redact content.
    -   Assemble compact evidence bundles with provenance.
    -   Deliverable: reflection context builder.
-   [ ] **P3.3 Build reflection generation**
    -   Generate structured observations, outcomes, failure modes, user
        corrections, uncertainties and candidate lessons.
    -   Require evidence references for factual claims.
    -   Deliverable: reflection service and prompt/version registry.
-   [ ] **P3.4 Add epistemic labels**
    -   Use `observed`, `inferred`, `hypothesis`, `verified` and
        `decision`.
    -   Record confidence and confidence rationale separately.
    -   Require independent evidence before a hypothesis can be marked
        verified.
    -   Deliverable: epistemic validation rules.
-   [ ] **P3.5 Create finding lifecycle**
    -   Support identified, investigating, substantiated, disputed,
        resolved and superseded states.
    -   Deduplicate similar findings while preserving links to each
        supporting episode.
    -   Deliverable: finding service.
-   [ ] **P3.6 Evaluate reflection quality**
    -   Build a labelled dataset of good/bad reflections and evidence
        attribution.
    -   Evaluate factual grounding, completeness, usefulness,
        calibration and privacy.
    -   Deliverable: reflection evaluation suite.

**Dependencies:** P2.\
**Exit criteria:** Every substantive finding has evidence; unsupported
claims remain hypotheses; reflection quality is measured against a
versioned dataset.

## P4. Build specialist system auditors

**Outcome:** The Supervisor can diagnose specific classes of system
weakness.

### P4.1 Memory Auditor

-   [ ] Inventory memory stores, schemas, retrieval paths and lifecycle
    policies.
-   [ ] Detect duplicate, contradictory, stale, low-confidence and
    orphaned records.
-   [ ] Measure retrieval precision/recall, freshness and usefulness.
-   [ ] Identify missing context and over-retrieval.
-   [ ] Recommend consolidation, reclassification, linking, expiry or
    retrieval-policy changes.
-   [ ] Never rewrite canonical memory directly.
-   [ ] Deliverable: memory audit report and proposal generator.

### P4.2 Agent Auditor

-   [ ] Inventory agent purpose, capabilities, tools, constraints and
    ownership.
-   [ ] Measure task success, reliability, latency, cost, handoffs and
    correction rates.
-   [ ] Detect role overlap, capability gaps, poor routing and excessive
    delegation.
-   [ ] Compare actual behaviour with agent contracts.
-   [ ] Recommend role changes, routing changes, retirement or new agent
    proposals.
-   [ ] Deliverable: agent capability map and audit report.

### P4.3 Skill Auditor

-   [ ] Inventory skills, triggers, instructions, dependencies, owners
    and versions.
-   [ ] Evaluate invocation relevance, completion quality and failure
    rates.
-   [ ] Detect duplicate, obsolete, overly broad or missing skills.
-   [ ] Recommend skill creation, decomposition, merge, update or
    retirement.
-   [ ] Deliverable: skill quality report.

### P4.4 Architecture and Contract Auditor

-   [ ] Compare ADRs and architecture docs with actual repository
    structure and runtime behaviour.
-   [ ] Validate schemas, version compatibility, ownership and
    dependency boundaries.
-   [ ] Detect drift, dead code, duplicated responsibilities and
    undocumented interfaces.
-   [ ] Use deterministic static analysis before LLM-assisted
    interpretation.
-   [ ] Deliverable: architecture conformance report.

### P4.5 Auditor coordination

-   [ ] Define shared finding and evidence contracts.
-   [ ] Run auditors independently where possible.
-   [ ] Reconcile conflicting findings and preserve dissent.
-   [ ] Prevent an auditor from reviewing its own proposed change as the
    sole evaluator.
-   [ ] Deliverable: auditor orchestration workflow.

**Dependencies:** P1--P3 and source inventories.\
**Exit criteria:** Each auditor has fixtures, deterministic checks,
evaluation cases and a documented limitation statement.

## P5. Implement improvement proposals and prioritisation

**Outcome:** Findings become actionable, versioned proposals with
expected benefits, risks and test plans.

### Child tasks

-   [ ] **P5.1 Define proposal types**
    -   Memory restructure/promotion/retirement.
    -   Skill create/update/merge/retire.
    -   Agent create/update/retire/routing change.
    -   Prompt, workflow, retrieval, evaluation and architecture change.
    -   Deliverable: enumerated proposal taxonomy.
-   [ ] **P5.2 Implement proposal schema**
    -   Include problem, evidence, affected components, baseline
        versions, proposed diff, expected benefits, risks, confidence,
        impact, complexity, evaluation plan, rollback plan and status.
    -   Deliverable: `ImprovementProposal` model and JSON Schema.
-   [ ] **P5.3 Implement proposal lifecycle**
    -   Identified → Investigating → Proposed → Awaiting Evaluation →
        Evaluating → Awaiting Approval → Approved → Staged → Promoted →
        Monitoring → Accepted.
    -   Support rejected, withdrawn, blocked, superseded and rolled-back
        terminal/side states.
    -   Enforce legal transitions in application code.
    -   Deliverable: lifecycle state machine and tests.
-   [ ] **P5.4 Implement prioritisation**
    -   Score expected impact, confidence, risk, implementation effort,
        reversibility and strategic alignment.
    -   Do not optimise proposal acceptance rate as a proxy for value.
    -   Keep score components visible rather than hiding them in one
        opaque number.
    -   Deliverable: prioritisation service.
-   [ ] **P5.5 Generate review-ready diffs**
    -   Show current versus proposed agent/skill/prompt/workflow/memory
        configuration.
    -   Identify affected dependants and compatibility concerns.
    -   Deliverable: proposal renderer.
-   [ ] **P5.6 Preserve rejected alternatives**
    -   Record reviewer rationale, dissent, rejected options and
        supersession links.
    -   Deliverable: decision history.

**Dependencies:** P3 and P4.\
**Exit criteria:** Every proposal is evidence-backed, version-aware,
testable, reversible where feasible and governed by a legal lifecycle.

## P6. Build isolated experimentation and evaluation

**Outcome:** Candidate improvements are tested against a stable baseline
before human approval.

### Child tasks

-   [ ] **P6.1 Define environment isolation**
    -   Separate production, staging, evaluation and development.
    -   Ensure experiments cannot write to production memory or live
        user accounts.
    -   Deliverable: environment and credential boundary design.
-   [ ] **P6.2 Version datasets and baselines**
    -   Version task fixtures, expected outcomes, evaluator versions and
        baseline configurations.
    -   Protect golden datasets from agent write access.
    -   Deliverable: dataset registry and immutable baseline manifest.
-   [ ] **P6.3 Build experiment runner**
    -   Replay historical tasks or synthetic fixtures using baseline and
        candidate versions.
    -   Capture configuration, model/provider, seeds where applicable,
        tool versions and execution environment.
    -   Deliverable: reproducible experiment runner.
-   [ ] **P6.4 Define evaluation dimensions**
    -   Quality, task completion, factuality, retrieval relevance,
        reliability, latency, cost, safety, privacy and regressions.
    -   Include task-specific metrics rather than relying solely on a
        global score.
    -   Deliverable: metric registry.
-   [ ] **P6.5 Add independent evaluation**
    -   Use deterministic assertions and independent evaluator paths.
    -   Blind evaluators to candidate identity where practical.
    -   Require human review for high-impact or ambiguous results.
    -   Deliverable: evaluator suite.
-   [ ] **P6.6 Implement experiment comparison**
    -   Report baseline/candidate deltas, uncertainty, sample size,
        failure examples and regressions.
    -   Define minimum sample sizes and confidence thresholds per
        evaluation class.
    -   Deliverable: comparison report.
-   [ ] **P6.7 Add experiment safety controls**
    -   Resource budgets, timeouts, cancellation, sandboxing and data
        egress restrictions.
    -   Deliverable: experiment policy and tests.

**Dependencies:** P5 proposal contract and evaluation infrastructure.\
**Exit criteria:** A proposal cannot be marked evaluation-passed without
reproducible baseline/candidate results and protected critical checks.

## P7. Human governance, promotion and rollback

**Outcome:** A human can review, approve, stage, promote and reverse
changes with a complete audit trail.

### Child tasks

-   [ ] **P7.1 Build review interface**
    -   Present problem, evidence, confidence, proposed diff, evaluation
        results, risks and rollback plan.
    -   Make uncertainty and dissent visible.
    -   Deliverable: CLI/API review workflow.
-   [ ] **P7.2 Implement authenticated approvals**
    -   Bind approval to human identity, proposal version, exact diff
        hash and expiry.
    -   Reject stale approvals if the proposal changes.
    -   Prevent proposer identity from satisfying required independent
        review where policy demands separation.
    -   Deliverable: approval service.
-   [ ] **P7.3 Define approval classes**
    -   Low-risk reversible configuration changes.
    -   Memory lifecycle changes.
    -   Agent/skill/prompt/workflow changes.
    -   Security, privacy, policy, evaluation or architecture changes.
    -   Set stricter multi-party review for high-impact changes.
    -   Deliverable: approval matrix.
-   [ ] **P7.4 Implement staging**
    -   Apply approved changes to staging only.
    -   Verify signatures/hashes, schema compatibility, health checks
        and regression gates.
    -   Deliverable: staging deployment adapter.
-   [ ] **P7.5 Implement promotion**
    -   Require valid approval, passing evaluations, successful staging
        and rollback readiness.
    -   Record exact artefact versions and deployment identity.
    -   Deliverable: promotion service.
-   [ ] **P7.6 Implement monitoring and rollback**
    -   Compare post-promotion metrics to guardrails.
    -   Automatically halt rollout or initiate pre-authorised rollback
        when a defined safety threshold is breached.
    -   Do not let the Supervisor redefine thresholds during an
        incident.
    -   Deliverable: monitor and rollback controller.
-   [ ] **P7.7 Implement audit and incident review**
    -   Record approval, deployment, health, rollback and post-incident
        analysis.
    -   Deliverable: auditable change history.

**Dependencies:** P0, P1, P5 and P6.\
**Exit criteria:** No production promotion can occur without
authenticated approval, passing evaluation and a tested recovery path.

## P8. Operationalise the Supervisor

**Outcome:** The Supervisor operates reliably, with useful reporting and
bounded overhead.

### Child tasks

-   [ ] **P8.1 Define operating schedules and triggers**
    -   Session-end reflection.
    -   Workflow-completion reflection.
    -   Scheduled system audits.
    -   Event-triggered investigations for repeated failures or
        regressions.
    -   Avoid running expensive meta-analysis on every event.
    -   Deliverable: trigger policy.
-   [ ] **P8.2 Build Supervisor CLI**
    -   `supervisor status`
    -   `supervisor events inspect`
    -   `supervisor reflect --scope session`
    -   `supervisor audit memory`
    -   `supervisor audit agents`
    -   `supervisor audit skills`
    -   `supervisor audit architecture`
    -   `supervisor proposals list`
    -   `supervisor proposal show <id>`
    -   `supervisor experiment run <id>`
    -   `supervisor approval record <id>`
    -   `supervisor deploy stage <id>`
    -   `supervisor deploy promote <id>`
    -   `supervisor rollback <deployment-id>`
    -   `supervisor doctor`
    -   Deliverable: CLI and help documentation.
-   [ ] **P8.3 Build operational dashboard/report**
    -   Show system health, findings, proposals, experiment results,
        approvals, recent promotions and regressions.
    -   Deliverable: report or dashboard.
-   [ ] **P8.4 Establish SLOs and budgets**
    -   Ingestion reliability and lag.
    -   Reflection completion and cost.
    -   Audit duration.
    -   Storage growth and backup success.
    -   Deliverable: operational SLOs and budgets.
-   [ ] **P8.5 Add end-to-end acceptance tests**
    -   Inject a known failure.
    -   Verify observation, reflection, finding, proposal, experiment,
        approval, staged change, promotion and monitoring.
    -   Verify that no approval means no promotion.
    -   Verify rollback restores the previous known-good state.
    -   Deliverable: end-to-end acceptance suite.
-   [ ] **P8.6 Pilot and calibrate**
    -   Run in observe-only mode first.
    -   Compare findings with human review.
    -   Tune false positives and missed detections.
    -   Enable experiments only after observation quality is adequate.
    -   Deliverable: pilot report and go/no-go recommendation.

**Dependencies:** P0--P7.\
**Exit criteria:** The Supervisor meets agreed SLOs, has calibrated
findings and demonstrates safe end-to-end operation.

------------------------------------------------------------------------

## 4. Recommended execution sequence

  ------------------------------------------------------------------------
  Wave                    Work                     Parallelism
  ----------------------- ------------------------ -----------------------
  0                       P0 constitution,         Architect + security
                          ownership, threat model, reviewer
                          ADRs                     

  1                       P1 schema/storage and P2 Data engineer +
                          event contracts          observation engineer,
                                                   after contracts
                                                   stabilise

  2                       P2 instrumentation and   Separate owners, shared
                          P3 reflection            event contracts

  3                       P4 auditors              Memory, agent, skill
                                                   and architecture
                                                   auditors in parallel

  4                       P5 proposals             Architect + application
                                                   engineer

  5                       P6                       Evaluation engineer,
                          evaluation/experiments   with auditors providing
                                                   fixtures

  6                       P7 governance/promotion  Security/governance +
                                                   platform engineer

  7                       P8 pilot/operations      Integrated team
  ------------------------------------------------------------------------

### Anti-collision rules

-   One named owner per file or subsystem during a work wave.
-   Shared schemas are changed through a designated contract owner.
-   Specialists submit findings and patches; they do not independently
    redefine interfaces.
-   Do not run agent/skill auditors against a moving target without
    recording the inspected commit/version.
-   Golden datasets, policy files and approval logic require protected
    ownership.
-   Integration happens at explicit checkpoints, not by concurrent edits
    to shared files.
-   Every PR states its parent task IDs, test evidence, migration impact
    and rollback considerations.

## 5. Core data models

The following are logical Pydantic-style models. Production
implementations should add strict validation, bounded strings/arrays,
timezone-aware timestamps, schema versioning and domain-specific
validators.

### Shared primitives

``` python
from datetime import datetime
from enum import StrEnum
from typing import Any
from pydantic import BaseModel, ConfigDict, Field

class StrictModel(BaseModel):
    model_config = ConfigDict(
        extra="forbid",
        validate_assignment=True,
        str_strip_whitespace=True,
    )

class EpistemicStatus(StrEnum):
    OBSERVED = "observed"
    INFERRED = "inferred"
    HYPOTHESIS = "hypothesis"
    VERIFIED = "verified"
    DECISION = "decision"

class Sensitivity(StrEnum):
    PUBLIC = "public"
    INTERNAL = "internal"
    CONFIDENTIAL = "confidential"
    RESTRICTED = "restricted"

class EvidenceRef(StrictModel):
    evidence_id: str
    source_type: str
    source_id: str
    source_version: str | None = None
    content_hash: str | None = None
    locator: str | None = None
    observed_at: datetime
    sensitivity: Sensitivity = Sensitivity.INTERNAL
```

### SupervisorEvent

``` python
class SupervisorEvent(StrictModel):
    event_id: str
    event_type: str
    schema_version: str
    occurred_at: datetime
    recorded_at: datetime
    actor_type: str
    actor_id: str
    subject_type: str | None = None
    subject_id: str | None = None
    domain: str
    workspace_id: str
    correlation_id: str
    causation_id: str | None = None
    source_version: str | None = None
    sensitivity: Sensitivity
    payload: dict[str, Any]
    payload_hash: str
```

### Reflection

``` python
class Reflection(StrictModel):
    reflection_id: str
    scope: str  # session | workflow | system
    scope_id: str
    created_at: datetime
    generator_version: str
    evidence: list[EvidenceRef]
    observations: list[str]
    outcomes: list[str]
    failures: list[str]
    corrections: list[str]
    uncertainties: list[str]
    candidate_lessons: list[str]
    status: str
```

### Finding

``` python
class Finding(StrictModel):
    finding_id: str
    category: str  # memory | agent | skill | architecture | workflow
    title: str
    description: str
    epistemic_status: EpistemicStatus
    confidence: float = Field(ge=0.0, le=1.0)
    confidence_rationale: str
    evidence: list[EvidenceRef]
    affected_components: list[str]
    first_observed_at: datetime
    last_observed_at: datetime
    status: str
    supersedes: list[str] = []
```

### ImprovementProposal

``` python
class ImprovementProposal(StrictModel):
    proposal_id: str
    proposal_type: str
    title: str
    problem_statement: str
    supporting_findings: list[str]
    supporting_evidence: list[EvidenceRef]
    affected_components: list[str]
    baseline_versions: dict[str, str]
    proposed_changes: list[dict[str, Any]]
    proposed_diff_hash: str
    expected_benefits: list[str]
    expected_risks: list[str]
    confidence: float = Field(ge=0.0, le=1.0)
    impact: str
    implementation_complexity: str
    evaluation_plan_id: str
    rollback_plan: str
    status: str
    proposer_id: str
    created_at: datetime
    updated_at: datetime
    version: int = Field(ge=1)
```

### ExperimentRun

``` python
class ExperimentRun(StrictModel):
    experiment_id: str
    proposal_id: str
    baseline_manifest_id: str
    candidate_manifest_id: str
    dataset_version: str
    evaluator_version: str
    environment: str
    started_at: datetime
    completed_at: datetime | None = None
    metrics: dict[str, float]
    regressions: list[str]
    failure_examples: list[EvidenceRef]
    reproducibility_manifest: dict[str, Any]
    result: str
```

### ApprovalDecision

``` python
class ApprovalDecision(StrictModel):
    approval_id: str
    proposal_id: str
    proposal_version: int
    diff_hash: str
    reviewer_id: str
    reviewer_role: str
    decision: str  # approved | rejected | changes_requested
    rationale: str
    decided_at: datetime
    expires_at: datetime | None = None
    authentication_reference: str
```

### DeploymentRecord

``` python
class DeploymentRecord(StrictModel):
    deployment_id: str
    proposal_id: str
    proposal_version: int
    approved_diff_hash: str
    environment: str
    previous_version: str
    deployed_version: str
    deployed_by: str
    deployed_at: datetime
    health_status: str
    rollback_target: str
    rollback_status: str | None = None
```

### AuditEvent

``` python
class AuditEvent(StrictModel):
    audit_id: str
    occurred_at: datetime
    actor_id: str
    actor_type: str
    action: str
    target_type: str
    target_id: str
    reason: str
    correlation_id: str
    outcome: str
    before_hash: str | None = None
    after_hash: str | None = None
```

## 6. Initial relational storage map

  -------------------------------------------------------------------------------
  Table                     Purpose                       Mutability
  ------------------------- ----------------------------- -----------------------
  `supervisor_events`       Ingested operational events   Append-only

  `evidence_records`        Normalised evidence           Append-only/versioned
                            references and hashes         

  `reflections`             Session/workflow/system       Versioned
                            reflections                   

  `findings`                Diagnosed system conditions   State transitions,
                                                          history retained

  `finding_evidence`        Finding-to-evidence links     Append-only

  `improvement_proposals`   Proposed changes              Versioned

  `proposal_evidence`       Proposal-to-evidence links    Append-only

  `experiment_runs`         Baseline/candidate runs       Append-only

  `experiment_metrics`      Metric observations           Append-only

  `approval_decisions`      Human decisions               Append-only

  `deployment_records`      Staging and production        Append-only
                            deployments                   

  `audit_events`            Governance and security audit Append-only

  `dataset_manifests`       Versioned dataset metadata    Immutable versions

  `component_manifests`     Agent/skill/prompt/workflow   Immutable versions
                            version snapshots             

  `outbox_events`           Reliable asynchronous         State-managed
                            dispatch                      

  `schema_migrations`       Database schema version       Migration-managed
  -------------------------------------------------------------------------------

Use foreign keys, unique event IDs, indexes on time/scope/status, and
explicit workspace/domain scoping. Store large payloads outside the
primary relational tables only when necessary, with content hashes and
access-controlled references.

## 7. Initial JSON Schema contracts

Store canonical schemas under:

``` text
shared/schemas/supervisor/
  SupervisorEvent.schema.json
  Reflection.schema.json
  Finding.schema.json
  ImprovementProposal.schema.json
  ExperimentRun.schema.json
  ApprovalDecision.schema.json
  DeploymentRecord.schema.json
  AuditEvent.schema.json
```

All schemas should declare `$schema`, stable `$id`, `title`,
`description`, `type`, `required`, `properties`,
`additionalProperties: false` and explicit versioning. Use JSON Schema
Draft 2020-12.

Example `ImprovementProposal.schema.json`:

``` json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://butler.local/schemas/supervisor/ImprovementProposal.schema.json",
  "title": "ImprovementProposal",
  "type": "object",
  "additionalProperties": false,
  "required": [
    "proposal_id",
    "proposal_type",
    "title",
    "problem_statement",
    "supporting_findings",
    "supporting_evidence",
    "affected_components",
    "baseline_versions",
    "proposed_changes",
    "proposed_diff_hash",
    "expected_benefits",
    "expected_risks",
    "confidence",
    "impact",
    "implementation_complexity",
    "evaluation_plan_id",
    "rollback_plan",
    "status",
    "proposer_id",
    "created_at",
    "updated_at",
    "version"
  ],
  "properties": {
    "proposal_id": {"type": "string", "minLength": 1},
    "proposal_type": {
      "type": "string",
      "enum": [
        "memory_restructure", "memory_promotion", "memory_retirement",
        "skill_create", "skill_update", "skill_merge", "skill_retire",
        "agent_create", "agent_update", "agent_retire",
        "agent_routing_change", "prompt_update", "workflow_update",
        "retrieval_update", "evaluation_update", "architecture_change"
      ]
    },
    "title": {"type": "string", "minLength": 1, "maxLength": 200},
    "problem_statement": {"type": "string", "minLength": 1},
    "supporting_findings": {"type": "array", "items": {"type": "string"}},
    "supporting_evidence": {
      "type": "array",
      "items": {"$ref": "#/$defs/evidenceRef"},
      "minItems": 1
    },
    "affected_components": {"type": "array", "items": {"type": "string"}},
    "baseline_versions": {
      "type": "object",
      "additionalProperties": {"type": "string"}
    },
    "proposed_changes": {"type": "array", "items": {"type": "object"}},
    "proposed_diff_hash": {"type": "string", "minLength": 1},
    "expected_benefits": {"type": "array", "items": {"type": "string"}},
    "expected_risks": {"type": "array", "items": {"type": "string"}},
    "confidence": {"type": "number", "minimum": 0, "maximum": 1},
    "impact": {"type": "string"},
    "implementation_complexity": {"type": "string"},
    "evaluation_plan_id": {"type": "string"},
    "rollback_plan": {"type": "string", "minLength": 1},
    "status": {"type": "string"},
    "proposer_id": {"type": "string"},
    "created_at": {"type": "string", "format": "date-time"},
    "updated_at": {"type": "string", "format": "date-time"},
    "version": {"type": "integer", "minimum": 1}
  },
  "$defs": {
    "evidenceRef": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "evidence_id", "source_type", "source_id", "observed_at", "sensitivity"
      ],
      "properties": {
        "evidence_id": {"type": "string"},
        "source_type": {"type": "string"},
        "source_id": {"type": "string"},
        "source_version": {"type": ["string", "null"]},
        "content_hash": {"type": ["string", "null"]},
        "locator": {"type": ["string", "null"]},
        "observed_at": {"type": "string", "format": "date-time"},
        "sensitivity": {
          "type": "string",
          "enum": ["public", "internal", "confidential", "restricted"]
        }
      }
    }
  }
}
```

The other schemas should be generated from the Pydantic models or
maintained with contract tests to prevent divergence. Do not
hand-maintain two independent definitions without automated parity
checks.

## 8. Initial quality gates and success measures

These are proposed launch gates, not claims about current system
performance.

  -----------------------------------------------------------------------
  Dimension                           Initial gate
  ----------------------------------- -----------------------------------
  Schema validity                     100% for accepted persisted records

  Evidence provenance                 100% of material findings and
                                      proposals

  Approval enforcement                100% of production promotions
                                      authenticated

  Unapproved production writes        Zero

  Protected evaluation integrity      Zero agent-originated unauthorised
                                      edits

  Cross-domain contamination          Zero

  Backup restore                      Successful tested restore

  Event idempotency                   Duplicate delivery causes no
                                      duplicate logical event

  Rollback readiness                  100% of production promotions have
                                      tested recovery path

  Reflection evidence completeness    ≥90% for accepted reflections, then
                                      calibrate

  Retrieval/auditor quality           Establish baseline before setting
                                      improvement target
  -----------------------------------------------------------------------

Track false positives, missed findings, proposal usefulness, realised
impact, regressions, latency, cost and supervisor overhead. Proposal
acceptance rate is not a success metric in isolation.

## 9. First implementation sprint

Do not attempt the entire Supervisor at once. Deliver a small,
verifiable vertical slice.

1.  Approve P0 charter and authority matrix.
2.  Create `core/intelligence/supervisor/` package.
3.  Implement Pydantic models for `SupervisorEvent`, `EvidenceRef`,
    `Finding`, `ImprovementProposal` and `AuditEvent`.
4.  Add JSON Schema export and contract tests.
5.  Create SQLite migrations and repositories.
6.  Ingest a small set of existing workflow/agent/tool events.
7.  Generate one session reflection with evidence references.
8.  Create one proposal from a seeded known issue.
9.  Prove the proposal cannot be approved or promoted by the Supervisor.
10. Produce an audit report and restore-test the database.

**Sprint exit:** A working observe → reflect → finding → proposal path,
with sovereign persistence, provenance, audit and no production
mutation.

## 10. Definition of done

The Supervisor is not complete merely because it can generate insightful
prose. It is complete when it can reliably demonstrate:

-   what it observed;
-   which evidence supports its interpretation;
-   what remains uncertain;
-   which component/version it proposes to change;
-   how the candidate was tested against a stable baseline;
-   who authorised the exact change;
-   what was deployed;
-   whether the change improved the intended outcome;
-   how to reverse it;
-   and how the entire sequence can be audited and reproduced.
