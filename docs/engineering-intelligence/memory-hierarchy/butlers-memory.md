# BUTLER'S MEMORY
## Memory Architecture, Knowledge Governance and System Intelligence

**System:** Butler  
**Document:** Memory Architecture Specification  
**Status:** Foundational specification  
**Scope:** Butler intelligence runtime, memory subsystems, agents, workflows and Supervisor  
**Audience:** Architecture agents, engineering agents, memory agents, Supervisor and system orchestrators  
**Document authority:** Foundational architectural requirements  
**Implementation status:** To be assessed by the implementing agents

---

# 1. Vision and purpose

Butler requires a persistent, structured and evolving memory system that allows it to retain useful experiences, accumulate knowledge, develop repeatable capabilities, respect established constraints, investigate uncertainty and maintain continuity across tasks.

Memory is not simply conversation history.

A useful memory system must understand the difference between:

- Something that happened.
- Something that has been established as true.
- Something that describes how work should be performed.
- Something that must be followed.
- Something that might be true but remains unverified.
- Something that is currently happening.

These distinctions form the six foundational memory categories.

The memory architecture must support both the day-to-day operation of Butler and the long-term improvement of Butler as an intelligent system.

It must also support multiple agents, persistent workflows, independent evaluations, governed knowledge promotion and controlled system evolution.

## 1.1 Primary objectives

1. Maintain continuity across conversations, sessions and workflows.
2. Preserve significant experiences and their supporting evidence.
3. Build a reliable and reusable knowledge base.
4. Accumulate repeatable procedures and operational capabilities.
5. Preserve approved architectural, security and governance constraints.
6. Retain uncertainty without converting speculation into fact.
7. Recover interrupted work without losing execution context.
8. Support coordinated multi-agent operation.
9. Enable the Supervisor to evaluate memory quality and recommend improvements.
10. Protect user, customer and organisational information.
11. Maintain provenance, ownership, authority and lifecycle for all persistent information.
12. Support retrieval appropriate to the task, user, agent and permission context.

## 1.2 Foundational design principle

Memory categories describe the meaning of information, not necessarily its physical storage location.

The six categories must remain logically distinguishable even if they share a database, storage engine, search index or infrastructure service.

The architecture must not assume that six memory categories require six independent databases.

Likewise, storage technologies must not determine the conceptual memory model.

---

# 2. Butler's six memory categories

The foundational memory categories are:

| ID | Category | Primary question | Information type |
|---|---|---|---|
| MEM-01 | Episodic | What happened? | Experiences and events |
| MEM-02 | Semantic | What do we know? | Facts and established knowledge |
| MEM-03 | Procedural | How do we do it? | Procedures and capabilities |
| MEM-04 | Normative | What must we follow? | Rules, decisions and constraints |
| MEM-05 | Hypothesis | What might be true? | Unverified ideas and explanations |
| MEM-06 | Task-state | What is happening now? | Active working context |

These are distinct knowledge categories, not a ranking of importance.

Each category has different requirements for evidence, authority, retention, retrieval, promotion and modification.

## 2.1 Episodic memory

**Purpose: Preserve experiences.**

Episodic memory records significant events and experiences involving Butler, its users, agents, tools and workflows.

It is the historical evidence base from which Butler can learn.

### Examples

- A user requested a software architecture review.
- An agent investigated an authentication failure.
- A tool returned an unexpected result.
- A deployment succeeded.
- A workflow failed.
- A user corrected an incorrect response.
- A decision was made during a project discussion.
- An agent completed a task with a particular outcome.

### Required information

- Episode identifier.
- Event type.
- Event timestamp.
- Originating user, agent or system.
- Relevant session and workflow identifiers.
- Context and purpose.
- Actions performed.
- Tools and agents involved.
- Observations.
- Supporting evidence.
- Decisions and interpretations.
- User corrections.
- Outcomes.
- Confidence where interpretation is involved.
- Classification and sensitivity.
- Ownership and scope.
- Retention requirements.

### Required capabilities

- Persistent experience capture.
- Event correlation.
- Retrieval of original experiences.
- Experience relationships.
- Provenance preservation.
- Identification of repeated experiences.
- Outcome analysis.
- User correction tracking.
- Retention and deletion governance.
- Privacy-aware access.

### Governance

An episodic record is evidence of an experience, not proof that every interpretation recorded within it is correct.

Observations, interpretations and conclusions must remain distinguishable.

Episodes must not automatically become permanent semantic knowledge.

### Supervisor responsibilities

- Identify missing or incomplete experiences.
- Identify repeated events and patterns.
- Evaluate experience quality.
- Detect contradictions between recorded experiences.
- Identify potentially valuable knowledge.
- Recommend retention, consolidation or retirement.
- Evaluate whether experiences are producing useful learning.

---

## 2.2 Semantic memory

**Purpose: Preserve established knowledge.**

Semantic memory contains facts, concepts, entities, relationships and verified knowledge accumulated from experiences and trusted sources.

It represents what Butler currently understands to be true.

### Examples

- Butler uses a Swift macOS host.
- Butler's intelligence runtime uses Python.
- A component has a documented responsibility.
- A service requires a particular authentication mechanism.
- A documented architectural dependency exists.
- A particular workflow has an established technical requirement.

### Required information

- Knowledge identifier.
- Knowledge statement.
- Knowledge category or subject.
- Entity and relationship references.
- Supporting evidence.
- Source provenance.
- Verification status.
- Confidence.
- Owner and scope.
- Classification.
- Creation and verification timestamps.
- Last review timestamp.
- Validity or review requirements.
- Version and supersession information.

### Required capabilities

- Persistent knowledge management.
- Entity and relationship management.
- Search and retrieval.
- Evidence-based verification.
- Duplicate detection.
- Contradiction detection.
- Knowledge versioning.
- Supersession.
- Staleness detection.
- Permission-aware retrieval.
- Source traceability.

### Governance

Semantic knowledge must distinguish:

- Verified facts.
- Source-reported facts.
- Derived conclusions.
- Inferences.
- Time-sensitive information.
- Unverified claims.

Confidence must not be treated as a substitute for evidence.

Knowledge may become stale, invalid or superseded.

A record must not silently overwrite historical knowledge.

### Supervisor responsibilities

- Evaluate knowledge quality.
- Identify unsupported claims.
- Identify duplicate concepts.
- Identify contradictory records.
- Identify outdated information.
- Evaluate retrieval effectiveness.
- Identify missing relationships.
- Recommend verification, consolidation, promotion or retirement.

---

## 2.3 Procedural memory

**Purpose: Preserve repeatable methods.**

Procedural memory contains established ways of performing tasks and achieving outcomes.

It represents how Butler performs work.

Procedural memory connects knowledge with action.

### Examples

- How to investigate a failed integration.
- How to validate a code change.
- How to prepare a software release.
- How to conduct a security review.
- How to onboard a new agent.
- How to process a user correction.
- How to perform an approved memory promotion.
- How to recover an interrupted workflow.

### Required information

- Procedure identifier.
- Procedure name.
- Purpose.
- Scope.
- Preconditions.
- Required capabilities.
- Required knowledge.
- Inputs.
- Expected outputs.
- Validation criteria.
- Failure conditions.
- Dependencies.
- Ownership.
- Approval status.
- Version.
- Execution evidence.
- Review and retirement information.

### Required capabilities

- Procedure discovery.
- Procedure versioning.
- Procedure evaluation.
- Procedure-to-skill relationships.
- Procedure-to-agent relationships.
- Execution history.
- Success and failure analysis.
- Procedure improvement proposals.
- Retirement and supersession.

### Governance

Procedural memory must distinguish an established procedure from an experimental approach.

A successful individual execution does not automatically establish a universally valid procedure.

Procedures must have defined applicability and limitations.

### Relationship to skills

Procedural memory and agent skills are related but distinct.

Procedural memory represents the knowledge of how work should be performed.

A skill is an operational instruction or capability artefact used by an agent to perform work.

Skills may reference procedural knowledge. Procedures may be evaluated through skill execution.

Neither should silently replace permanent governance rules.

### Supervisor responsibilities

- Identify recurring successful approaches.
- Identify ineffective or outdated procedures.
- Detect duplicated procedures.
- Identify missing operational capabilities.
- Evaluate execution outcomes.
- Recommend procedure creation, modification, merging or retirement.
- Evaluate whether skill implementations faithfully represent approved procedures.

---

## 2.4 Normative memory

**Purpose: Preserve accepted constraints and decisions.**

Normative memory contains the rules, standards, approved decisions and constraints that govern Butler's operation.

It represents what Butler must follow.

This category is particularly important for architecture, security, privacy and system governance.

### Examples

- Security requirements.
- Approved architectural decisions.
- Data classification requirements.
- Permission boundaries.
- Human approval requirements.
- Retention and deletion policies.
- Coding standards.
- Agent authority restrictions.
- Repository governance.
- Approved technology constraints.

### Required information

- Decision or policy identifier.
- Statement of the requirement.
- Scope.
- Rationale.
- Supporting evidence.
- Author or owner.
- Approval authority.
- Approval record.
- Effective date.
- Review requirements.
- Version.
- Supersession history.
- Affected components.
- Enforcement relationship.
- Classification.

### Required capabilities

- Governed decision registry.
- Policy and constraint traceability.
- Approval management.
- Versioning.
- Supersession.
- Review and expiry.
- Change history.
- Conflict detection.
- Relationship to architecture and implementation.
- Enforcement traceability.

### Governance

Normative memory has stronger authority requirements than ordinary knowledge.

An agent must not promote its own observations or hypotheses into permanent normative requirements.

Approval must be explicit and attributable.

A normative record describing a rule is not itself necessarily the mechanism enforcing that rule.

Executable security and authorisation controls must remain independently enforced.

### Relationship to repository instructions

The following are governed operational authority artefacts:

- Root `AGENTS.md`.
- Root `CLAUDE.md`.
- Root `SUPERVISOR.md`.
- Repository rules.
- Approved agent instructions.
- Approved security policies.
- Protected evaluation criteria.
- Approved architectural decisions.

These artefacts must not be treated as ordinary editable memories.

Changes must follow repository governance and approval requirements.

### Supervisor responsibilities

- Identify conflicting constraints.
- Detect architectural and implementation drift.
- Identify missing approvals.
- Evaluate policy consistency.
- Identify obsolete decisions.
- Recommend changes through governed proposals.
- Maintain traceability between decisions and affected components.

The Supervisor cannot approve or modify its own authority boundaries.

---

## 2.5 Hypothesis memory

**Purpose: Preserve uncertainty and potential explanations.**

Hypothesis memory contains unverified explanations, ideas, suspicions, predictions and improvement opportunities.

It provides a safe place for Butler to reason about what might be true without representing speculation as established knowledge.

### Examples

- An agent may be failing because its instructions are ambiguous.
- A retrieval problem may be caused by poor metadata.
- Two agents may have overlapping responsibilities.
- A procedure may be missing an important validation step.
- A new architecture may improve reliability.
- A repeated incident may share an underlying cause.

### Required information

- Hypothesis identifier.
- Statement.
- Originating observation.
- Supporting evidence.
- Contradicting evidence.
- Confidence.
- Uncertainty.
- Affected entities and components.
- Proposed verification method.
- Evaluation criteria.
- Experiment references.
- Owner.
- Creation and review timestamps.
- Status.
- Promotion or rejection decision.

### Required capabilities

- Hypothesis capture.
- Evidence association.
- Confidence tracking.
- Contradictory evidence management.
- Hypothesis comparison.
- Experiment linkage.
- Verification.
- Promotion.
- Rejection.
- Retirement.

### Governance

Hypotheses must remain explicitly provisional.

They must not be retrieved or presented as verified facts without their provisional status.

A hypothesis must not become semantic or normative memory solely because an LLM expresses high confidence.

Promotion requires supporting evidence and the applicable approval.

### Supervisor responsibilities

- Form hypotheses from observed patterns.
- Identify unsupported explanations.
- Identify competing explanations.
- Propose verification experiments.
- Evaluate experiment results.
- Recommend promotion or rejection.
- Retain evidence of failed hypotheses where useful.
- Prevent repeated investigation of previously disproven ideas.

---

## 2.6 Task-state memory

**Purpose: Preserve current working context.**

Task-state memory represents active work and temporary operational context.

It allows Butler to maintain continuity across interruptions, delegation, process restarts and long-running workflows.

### Examples

- A user's active request.
- An architectural investigation in progress.
- A multi-agent workflow.
- Current agent assignments.
- Completed subtasks.
- Pending tasks.
- Dependencies.
- Blockers.
- Temporary decisions.
- Intermediate results.
- Workflow checkpoints.

### Required information

- Task identifier.
- Parent task identifier.
- Workflow identifier.
- Session identifier.
- Current objective.
- Current plan.
- Assigned agent.
- Execution status.
- Dependencies.
- Blockers.
- Intermediate results.
- Checkpoint information.
- Relevant context references.
- Last updated timestamp.
- Expiry or retention policy.
- Completion outcome.

### Required capabilities

- Persistent active state.
- Workflow recovery.
- Checkpoint management.
- Agent coordination.
- Dependency tracking.
- Task ownership.
- State transitions.
- Interruption handling.
- Expiration and cleanup.
- Conversion into episodic history upon completion.

### Governance

Task-state memory is temporary operational context.

It must not automatically become permanent semantic, procedural or normative knowledge.

Completion, abandonment and interruption must be distinguishable.

Temporary decisions must not silently become approved architectural decisions.

### Supervisor responsibilities

- Identify workflow bottlenecks.
- Evaluate task completion patterns.
- Identify coordination problems.
- Detect abandoned or stale work.
- Evaluate checkpoint reliability.
- Recommend workflow improvements.

The Supervisor should not interfere with ordinary task execution unless a system-level issue or governance condition warrants intervention.

---

# 3. Memory domains and ownership

Butler must maintain distinct information domains.

The six memory categories describe knowledge type. Domains describe ownership, access and permitted use.

## 3.1 Engineering memory

Engineering memory contains institutional knowledge about Butler itself.

It includes:

- Development experiences.
- Architecture.
- Technical knowledge.
- Engineering procedures.
- Security requirements.
- Agent definitions.
- Skill definitions.
- Evaluation results.
- System improvement hypotheses.
- Approved engineering decisions.

Engineering memory supports long-term development and continuity across contributors and development agents.

### Requirements

- Shared institutional knowledge.
- Clear ownership and provenance.
- Versioned knowledge.
- Controlled contributions.
- Human approval for permanent knowledge promotion.
- No unrestricted customer information.
- Traceability to repository and implementation evidence.
- Separation of local developer working state from approved shared knowledge.

## 3.2 Product and user memory

Product/user memory contains information belonging to Butler's users and customer organisations.

It includes:

- User preferences.
- Personal context.
- Conversation history.
- Relationships.
- Commitments.
- Work context.
- User-specific procedures.
- Delegated authority.
- Customer organisational knowledge.

### Requirements

- User and tenant ownership.
- Access control.
- Consent and purpose limitation.
- Data classification.
- Retention and deletion.
- Permission-aware retrieval.
- Source provenance.
- Sensitive information protection.
- Tenant isolation.
- Separation from engineering memory.

## 3.3 Domain isolation

Information must not move between engineering and product/user memory without an explicitly authorised and governed process.

Customer content must not be used as an unrestricted source of engineering knowledge.

The Supervisor may evaluate appropriately governed aggregate system performance information.

It must not acquire unrestricted access to customer memory.

## 3.4 Additional ownership scopes

The architecture must be capable of distinguishing:

- Global Butler system knowledge.
- Organisation-level knowledge.
- Project-level knowledge.
- User-level knowledge.
- Session-level information.
- Agent-specific operational context.
- Developer-local working knowledge.

The implementation must define how ownership, inheritance and access restrictions interact.

---

# 4. Memory metadata and common record requirements

Every persistent memory record must have sufficient metadata to establish its identity, meaning, ownership, authority and lifecycle.

The exact schema is an implementation responsibility.

The following conceptual attributes are mandatory requirements.

| Attribute | Purpose |
|---|---|
| Memory identifier | Unique identity |
| Memory category | One of the six categories |
| Domain | Engineering or product/user |
| Owner | Responsible user, organisation or system |
| Scope | Global, organisation, project, user or session |
| Content | Stored knowledge or state |
| Source | Origin of information |
| Provenance | How information was obtained |
| Confidence | Degree of confidence where applicable |
| Verification status | Evidence and verification state |
| Classification | Sensitivity and handling requirements |
| Relationships | Links to other memory records |
| Created timestamp | Initial creation |
| Updated timestamp | Last modification |
| Version | Record revision |
| Lifecycle status | Current state |
| Retention policy | Retention requirements |
| Approval reference | Governance decision where applicable |

## 4.1 Provenance

Every material knowledge record must retain its origin.

Possible origins include:

- User-provided information.
- Conversation.
- Tool output.
- External source.
- Agent observation.
- Workflow result.
- Experiment.
- Human approval.
- Derived analysis.

Derived knowledge must retain references to the source material from which it originated.

## 4.2 Authority

Every record must distinguish information authority.

Conceptual authority states include:

- Observed.
- Reported.
- Inferred.
- Hypothesised.
- Verified.
- Approved.
- Superseded.
- Rejected.

Authority is not equivalent to confidence.

A highly confident hypothesis is still a hypothesis.

## 4.3 Relationships

Memory records must support relationships such as:

- Derived from.
- Supported by.
- Contradicted by.
- Related to.
- Supersedes.
- Superseded by.
- Implements.
- Constrained by.
- Executed through.
- Produced by.
- Approved by.
- Evaluated through.

Relationships must preserve provenance and ownership boundaries.

---

# 5. Memory lifecycle

Memory must have an explicit lifecycle.

The conceptual lifecycle is:

**Capture → Classify → Retain → Verify → Evaluate → Promote → Monitor → Supersede or Retire**

Not all records progress through every stage.

## 5.1 Capture

Information enters Butler's memory through an authorised source.

Capture must preserve origin, timestamp, scope and relevant context.

## 5.2 Classification

Information is assigned:

- Memory category.
- Domain.
- Ownership.
- Scope.
- Sensitivity.
- Authority status.
- Retention requirements.

Classification must not rely solely on LLM judgement for security-sensitive decisions.

## 5.3 Retention

Information is retained according to its purpose, value, ownership and applicable policy.

Temporary task state must not be retained indefinitely by default.

Sensitive user information must respect consent and retention requirements.

## 5.4 Verification

Information that is intended to become established knowledge must be evaluated against appropriate evidence.

Verification requirements depend on the memory category and impact.

## 5.5 Evaluation

The system assesses:

- Relevance.
- Accuracy.
- Completeness.
- Provenance.
- Duplication.
- Contradiction.
- Sensitivity.
- Continued validity.

## 5.6 Promotion

Information may be proposed for movement into another category.

Examples:

- Repeated episodic experiences may support a semantic knowledge candidate.
- A verified semantic understanding may support a procedural candidate.
- A procedural requirement may lead to a normative decision proposal.
- A hypothesis may be verified and promoted to semantic knowledge.
- A completed task may produce an episodic record.

Promotion must not be automatic solely because of repetition or model confidence.

Applicable approval requirements must be satisfied.

## 5.7 Monitoring

Memory must remain subject to relevance and validity evaluation.

Time-sensitive information must have review or expiry requirements.

## 5.8 Supersession and retirement

Outdated or invalid knowledge must be capable of being superseded or retired.

Historical provenance must remain traceable.

Retirement must not be confused with deletion.

Deletion must follow the relevant ownership, consent, privacy and retention requirements.

---

# 6. Relationships between memory categories

The six categories are related but do not form a rigid hierarchy.

A record may relate to several categories.

An experience may generate a hypothesis. A verified hypothesis may become semantic knowledge. Semantic knowledge may support a procedure. A procedure may be constrained by normative requirements.

Task-state memory can produce episodes throughout execution.

Normative decisions can influence every other memory category.

## 6.1 Illustrative learning example

An integration fails during an engineering task.

**Task-state memory**

The investigation is active, with an assigned agent, pending tests and current blockers.

**Episodic memory**

The system records the incident, tool calls, evidence and outcome.

**Hypothesis memory**

The agent proposes that the failure may have resulted from an expired authentication token.

**Semantic memory**

Further evidence establishes the relevant authentication behaviour.

**Procedural memory**

An approved diagnostic procedure is created or updated.

**Normative memory**

If the investigation reveals a new security requirement, a formally approved decision establishes the constraint.

Not every incident should create six records. Each category must be used only when the information genuinely meets its requirements.

---

# 7. Storage and retrieval architecture requirements

Memory categories must remain independent of physical storage choices.

The architecture must distinguish:

1. Logical memory classification.
2. Physical storage.
3. Search and retrieval.
4. Lifecycle management.
5. Governance and authority.
6. Access and permissions.

The implementation must evaluate storage and retrieval requirements against actual workload characteristics.

## 7.1 Storage requirements

The memory architecture must support:

- Structured records.
- Relationships.
- Versioning.
- Provenance.
- Full-text search.
- Metadata filtering.
- Permission-aware retrieval.
- Transactional integrity where required.
- Recovery and backup.
- Retention and deletion.
- Multi-agent access.
- Controlled synchronisation.
- Auditability.

## 7.2 Retrieval requirements

Retrieval must consider:

- User identity.
- Agent identity.
- Organisation and tenant.
- Project scope.
- Current task.
- Memory category.
- Classification.
- Permission.
- Relevance.
- Recency.
- Verification status.
- Provenance.
- Current validity.

Retrieval must not return information merely because it is semantically similar.

Access permissions and ownership must be respected.

## 7.3 Memory retrieval context

The intelligence runtime must be capable of assembling relevant context from multiple memory categories.

A request may require:

- Relevant previous experiences.
- Established facts.
- Applicable procedures.
- Governing constraints.
- Current task state.
- Relevant hypotheses.

The context supplied to an agent must preserve distinctions between these sources.

An unverified hypothesis must not be presented as a verified fact.

A normative constraint must not be treated as an optional suggestion.

A temporary task state must not be confused with a permanent decision.

## 7.4 Retrieval provenance

Material retrieved knowledge must retain references to its originating records.

The system must be able to identify why information was included in a model context and which source records supported the answer or action.

---

# 8. Agent interaction with memory

Memory is a system capability available to authorised agents.

Agents must not have unrestricted authority over all memory categories.

## 8.1 Memory access

Agent access must be determined by:

- Agent identity.
- Agent purpose.
- Task context.
- Domain.
- Ownership.
- Classification.
- Permissions.
- Delegated authority.

## 8.2 Memory operations

Conceptual memory operations include:

- Retrieve.
- Observe.
- Capture.
- Associate.
- Propose.
- Verify.
- Update.
- Supersede.
- Retire.
- Delete.

These operations must have distinct permissions and governance requirements.

## 8.3 Agent responsibilities

Agents may capture authorised observations and contribute evidence.

Agents may propose knowledge candidates.

Agents may not independently convert unverified information into permanent approved knowledge.

Agents may not bypass domain or ownership restrictions.

Agents may not modify protected governance artefacts without explicit authority.

## 8.4 Shared agent learning

Agents may benefit from approved shared engineering knowledge.

Shared learning must preserve:

- Originating agent.
- Source evidence.
- Scope.
- Ownership.
- Approval status.
- Version.
- Applicability.

A lesson learned by one agent is not automatically a universally applicable system rule.

---

# 9. Supervisor and memory intelligence

The Supervisor evaluates Butler's memory system as part of its broader responsibility for system improvement.

It is not the unrestricted owner of memory.

Memory subsystems retain their own defined responsibilities and authority.

The Supervisor evaluates their operation and proposes governed improvements.

## 9.1 Supervisor memory responsibilities

The Supervisor must evaluate:

- Memory quality.
- Retrieval effectiveness.
- Knowledge duplication.
- Contradictory records.
- Stale information.
- Missing provenance.
- Incorrect classification.
- Inappropriate promotion.
- Retention problems.
- Cross-domain contamination.
- Missing relationships.
- Knowledge gaps.
- Lifecycle failures.

## 9.2 Supervisor learning responsibilities

The Supervisor must identify patterns in system performance.

It should be capable of proposing:

- Memory classification changes.
- Retrieval improvements.
- Memory consolidation.
- New relationships.
- New knowledge categories only through governed architectural review.
- Retention improvements.
- Promotion criteria changes.
- New evaluation scenarios.
- Improved memory quality controls.

## 9.3 Supervisor authority

The Supervisor may:

- Observe.
- Analyse.
- Reflect.
- Diagnose.
- Form hypotheses.
- Design experiments.
- Evaluate candidates.
- Produce proposals.
- Monitor approved changes.

The Supervisor must not independently:

- Grant itself additional permissions.
- Rewrite its own authority.
- Modify protected governance rules.
- Promote permanent knowledge without required approval.
- Change security enforcement.
- Access unauthorised customer information.
- Weaken evaluation criteria to manufacture success.

Permanent engineering knowledge promotion requires human approval.

---

# 10. Memory and system improvement lifecycle

The Supervisor must use a governed improvement lifecycle.

**Observe → Reflect → Diagnose → Hypothesise → Design → Experiment → Compare → Govern → Promote → Monitor**

## 10.1 Observe

Collect authorised system evidence, memory events, agent activity and workflow outcomes.

## 10.2 Reflect

Evaluate the meaning and quality of observed experiences.

## 10.3 Diagnose

Identify likely causes, gaps, contradictions and opportunities.

## 10.4 Hypothesise

Record potential explanations and improvement ideas as provisional knowledge.

## 10.5 Design

Define the proposed change, expected outcomes, risks and evaluation criteria.

## 10.6 Experiment

Evaluate the proposed improvement in an isolated and controlled environment.

## 10.7 Compare

Compare candidate outcomes against an established baseline.

## 10.8 Govern

Obtain the applicable approval.

## 10.9 Promote

Introduce approved changes into their intended environment.

## 10.10 Monitor

Evaluate whether the change produces its intended outcome and whether regressions occur.

---

# 11. Engineering memory governance

Engineering memory must support continuity across developers, agents and development sessions.

It must become a reliable institutional knowledge resource rather than a collection of unstructured notes.

## 11.1 Requirements

- Shared approved knowledge.
- Developer-local working context.
- Explicit knowledge ownership.
- Source provenance.
- Version history.
- Human approval for permanent knowledge promotion.
- Decision traceability.
- Knowledge retirement.
- Controlled synchronisation.
- Separation of working state from approved institutional knowledge.

## 11.2 Architectural knowledge

The system must preserve:

- Architecture decisions.
- Component responsibilities.
- System boundaries.
- Contracts.
- Dependencies.
- Security requirements.
- Technical constraints.
- Implementation status.
- Known limitations.
- Outstanding decisions.
- Superseded architecture.

## 11.3 Repository relationship

Repository artefacts remain authoritative for implementation and operational instructions according to their respective governance.

Memory may reference repository artefacts, but must not become an alternative uncontrolled source of truth.

Examples include:

- `AGENTS.md`
- `CLAUDE.md`
- `SUPERVISOR.md`
- Architecture decision records.
- Shared schemas.
- Agent definitions.
- Skill definitions.
- Security policies.
- Evaluation specifications.

Memory should preserve the rationale, provenance and relationships associated with these artefacts.

---

# 12. Product and user memory governance

Product/user memory is a separate information domain.

Its purpose is to support continuity, personalisation and organisational understanding for authorised users.

## 12.1 Requirements

- Explicit ownership.
- User and organisation scopes.
- Consent and purpose limitation.
- Sensitive information classification.
- Permission-aware retrieval.
- Retention controls.
- Deletion support.
- Provenance.
- User correction mechanisms.
- Tenant isolation.
- Access transparency.

## 12.2 Memory quality

Butler must be able to distinguish:

- User-stated information.
- Information inferred from behaviour.
- Information supplied by connected systems.
- Information derived from previous interactions.
- Information that has been corrected.
- Information that is no longer valid.

User corrections must have appropriate authority over previously inferred information.

## 12.3 Privacy boundaries

The system must not treat all user information as suitable for permanent memory.

Sensitive information must have appropriate restrictions.

Information must not be retained or shared beyond its authorised purpose.

Customer data must not be incorporated into engineering memory without a separately authorised process.

---

# 13. Security and memory protection

Memory is a security-sensitive system component.

It may contain confidential information, personal data, operational credentials references, organisational knowledge and privileged decisions.

## 13.1 Security requirements

- Identity-aware access.
- Role and attribute-based authorisation where appropriate.
- Tenant isolation.
- Resource-level permissions.
- Classification-aware retrieval.
- Encryption at rest and in transit.
- Provenance.
- Auditability.
- Retention and deletion.
- Least privilege.
- Controlled agent access.
- Backup and recovery.

## 13.2 Secrets

Secrets must not be stored as ordinary memory.

API keys, passwords, OAuth tokens and encryption keys belong in appropriate credential-management systems.

Memory may contain non-sensitive references to credentials, but never unrestricted access to the secret values.

## 13.3 Permission changes

Retrieval permissions must reflect current source permissions.

Revoked access must not remain available through previously indexed or cached memory without appropriate reauthorisation.

Derived information must retain relevant classification and ownership constraints.

## 13.4 Audit

Material memory operations must be traceable.

Audit information should include:

- Actor.
- Agent.
- Operation.
- Resource reference.
- Purpose.
- Decision.
- Policy version.
- Timestamp.
- Correlation identifier.

Audit records must not unnecessarily duplicate sensitive memory contents.

---

# 14. Memory quality and evaluation

Memory quality must be measurable.

The system must not assume that more memory means better intelligence.

## 14.1 Required evaluation dimensions

- Accuracy.
- Relevance.
- Completeness.
- Provenance.
- Freshness.
- Retrieval precision.
- Retrieval recall.
- Contradiction rate.
- Duplicate rate.
- Appropriate classification.
- Permission correctness.
- Retention compliance.
- Promotion quality.
- User correction responsiveness.

## 14.2 Retrieval evaluation

The system must evaluate whether:

- Relevant memories are retrieved.
- Irrelevant memories are excluded.
- Current information is preferred over superseded information.
- Verified knowledge is distinguished from hypotheses.
- Applicable procedures are available.
- Normative constraints are respected.
- Task state is correctly restored.
- Permissions are enforced.

## 14.3 Promotion evaluation

The system must evaluate whether information is promoted appropriately.

It must identify:

- Unsupported knowledge promotion.
- Premature procedural promotion.
- Inappropriate normative promotion.
- Repeated failed hypotheses.
- Duplicate knowledge.
- Incorrect retention.
- Loss of source provenance.

## 14.4 Supervisor evaluation

The Supervisor itself must be evaluated.

Required measures include:

- Finding precision.
- Finding relevance.
- Evidence completeness.
- Hypothesis verification quality.
- False-positive rate.
- Duplicate proposal rate.
- Experiment reproducibility.
- Improvement effectiveness.
- Regression rate.
- Governance compliance.
- Operational overhead.

Proposal acceptance alone is not a success metric.

---

# 15. Required system capabilities

The implementation must establish explicit capabilities for the following areas.

| Capability | Responsibility |
|---|---|
| Memory Registry | Defines and identifies memory records |
| Memory Classification | Assigns category, scope and sensitivity |
| Memory Capture | Records authorised information |
| Memory Repository | Maintains persistent records |
| Memory Relationships | Maintains links and dependencies |
| Memory Retrieval | Finds relevant permitted information |
| Memory Provenance | Preserves information origin |
| Memory Verification | Evaluates supporting evidence |
| Memory Lifecycle | Manages retention and state transitions |
| Memory Promotion | Governs movement between categories |
| Memory Governance | Applies authority and approval requirements |
| Memory Evaluation | Measures memory quality |
| Memory Audit | Preserves material operation history |
| Memory Recovery | Supports restoration and continuity |
| Memory Privacy | Enforces ownership, consent and deletion |
| Supervisor Intelligence | Evaluates system-wide memory performance |

These capabilities may be implemented as modules or services according to the architecture.

Their boundaries and responsibilities must remain explicit.

---

# 16. Required conceptual entities

The architecture must account for the following conceptual entities.

This list establishes domain coverage, not a mandatory database schema.

## Core memory entities

- MemoryRecord.
- MemoryCategory.
- MemoryDomain.
- MemoryScope.
- MemoryOwner.
- MemoryVersion.
- MemoryRelationship.
- MemorySource.
- MemoryEvidence.
- MemoryClassification.
- MemoryLifecycle.
- MemoryApproval.

## Episodic entities

- Experience.
- ExperienceEvent.
- WorkflowOutcome.
- UserCorrection.
- Observation.

## Semantic entities

- KnowledgeRecord.
- KnowledgeEntity.
- KnowledgeRelationship.
- KnowledgeVerification.
- KnowledgeSupersession.

## Procedural entities

- Procedure.
- ProcedureVersion.
- ProcedureExecution.
- ProcedureOutcome.
- ProcedureEvaluation.

## Normative entities

- GovernanceDecision.
- ArchitectureDecision.
- PolicyReference.
- Constraint.
- ApprovalDecision.

## Hypothesis entities

- Hypothesis.
- HypothesisEvidence.
- Experiment.
- ExperimentResult.
- VerificationDecision.

## Task-state entities

- Task.
- Subtask.
- Workflow.
- WorkflowCheckpoint.
- AgentAssignment.
- TaskDependency.
- ExecutionState.

## Supervisor entities

- SystemObservation.
- Reflection.
- DiagnosticFinding.
- ImprovementProposal.
- EvaluationRun.
- Baseline.
- Candidate.
- PromotionDecision.
- MonitoringResult.

---

# 17. Relationship to Butler's other subsystems

Memory is a foundational capability shared across Butler.

It must integrate with:

## 17.1 Intelligence runtime

Responsible for context assembly, reasoning, retrieval coordination and agent interaction with memory.

## 17.2 Agent orchestration

Responsible for task assignment, delegation, execution and workflow state.

## 17.3 Agent registry

Defines agent identities, responsibilities, capabilities and permissions.

## 17.4 Skill registry

Maintains reusable agent instructions and operational capabilities.

## 17.5 Tool registry

Defines available tools, capabilities, risk and execution constraints.

## 17.6 Evaluation system

Measures memory quality, agent performance, workflow outcomes and system improvement.

## 17.7 Security plane

Enforces identity, permissions, classification, access and audit requirements.

## 17.8 Supervisor

Evaluates the performance of these subsystems and proposes governed improvements.

No subsystem may bypass the applicable memory, security or governance requirements.

---

# 18. Implementation principles

The implementing agents must preserve the conceptual model while determining appropriate implementation details.

The following are architectural constraints.

1. The six memory categories must remain logically distinct.
2. The categories must not be confused with physical storage tiers.
3. Memory ownership and scope must be explicit.
4. Engineering and product/user memory must remain isolated.
5. Provenance must be retained.
6. Unverified information must remain visibly provisional.
7. Permanent knowledge promotion must be governed.
8. Normative authority must not be inferred from model confidence.
9. Task-state memory must have an explicit lifecycle.
10. Memory retrieval must respect permissions.
11. Memory changes must be auditable.
12. The Supervisor must not possess unrestricted self-modification authority.
13. Memory must support evaluation and measurable improvement.
14. Storage technology must follow requirements rather than dictate the domain model.
15. Implementation must integrate with existing Butler contracts and repository governance.

The implementation agents must assess existing repository structures before introducing new systems or duplicating existing capabilities.

---

# 19. Required implementation deliverables

The architecture and engineering agents must expand this specification into the following deliverables.

| ID | Deliverable | Required outcome |
|---|---|---|
| MEM-ARCH-01 | Memory domain architecture | Formal domain boundaries and responsibilities |
| MEM-ARCH-02 | Memory data model | Conceptual and validated record contracts |
| MEM-ARCH-03 | Memory relationship model | Entity and knowledge relationships |
| MEM-ARCH-04 | Memory lifecycle model | Classification, verification, promotion and retirement |
| MEM-ARCH-05 | Memory security model | Ownership, permissions and domain isolation |
| MEM-ARCH-06 | Memory retrieval requirements | Context assembly and relevance requirements |
| MEM-ARCH-07 | Memory evaluation specification | Quality and regression evaluation |
| MEM-ARCH-08 | Memory governance specification | Authority and approval model |
| MEM-ARCH-09 | Memory integration contracts | Agent, runtime and Supervisor interfaces |
| MEM-ARCH-10 | Migration and adoption plan | Relationship to existing Butler data and components |

The Supervisor and memory agents must also define:

- Memory quality dashboards or reports.
- Memory health evaluation.
- Knowledge promotion review.
- Memory contradiction resolution.
- Retention and staleness review.
- Retrieval regression testing.
- Cross-domain isolation testing.

---

# 20. Acceptance criteria

The memory architecture is acceptable when:

1. All six memory categories have explicit definitions and boundaries.
2. Every memory record has an identifiable owner and scope.
3. Records retain source provenance.
4. Verification status is distinguishable from confidence.
5. Hypotheses cannot silently become facts.
6. Procedures are distinguishable from normative rules.
7. Temporary task state is distinguishable from permanent knowledge.
8. Engineering and product/user memory are isolated.
9. Memory relationships are traceable.
10. Retrieval respects identity, ownership and permissions.
11. Superseded knowledge remains historically traceable.
12. Retention and deletion requirements are represented.
13. Memory quality can be evaluated.
14. The Supervisor can identify and propose improvements.
15. Governed promotion requires the applicable human approval.
16. Security enforcement is independent of LLM reasoning.
17. The architecture supports multiple agents and long-running workflows.
18. The system can recover relevant active task state.
19. Memory operations are auditable.
20. The design integrates with the existing Butler architecture without unnecessary duplication.

---

# 21. Architectural decisions reserved for implementation agents

This document intentionally does not prescribe:

- A specific database.
- A specific vector database.
- A graph database.
- A specific embedding model.
- A specific retrieval algorithm.
- A mandatory number of physical storage systems.
- A particular orchestration implementation.
- A specific schema framework beyond existing project requirements.
- A fixed deployment topology.

These decisions must be justified against the memory requirements, existing architecture, measured workloads, operational constraints and security requirements.

The implementing agents must not confuse choosing a storage technology with designing the memory model.

The conceptual architecture and governance requirements take precedence.

---

# 22. Final architectural principle

Butler's memory must evolve from a passive record of previous interactions into a governed institutional intelligence system.

It must remember experiences without confusing them with facts.

It must accumulate knowledge without losing evidence.

It must develop procedures without inventing authority.

It must respect constraints without treating every observation as a rule.

It must investigate uncertainty without presenting speculation as truth.

It must maintain working context without turning every temporary thought into permanent memory.

The Supervisor must continuously evaluate these capabilities and propose improvements while preserving human authority, privacy, security and system integrity.

**Butler's memory is not simply what the system remembers. It is the governed structure through which the system accumulates experience, establishes knowledge, develops capability and improves over time.**
