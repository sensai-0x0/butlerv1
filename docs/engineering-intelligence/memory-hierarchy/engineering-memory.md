and Rules in Claude Code
The most important architectural principle is this:

Do not treat Claude Code memory as a place to store everything Claude needs to know. Treat it as a carefully engineered knowledge system that gives the model the right information, at the right time, at the right level of authority.

A sophisticated Claude Code environment should distinguish between:
1. Memory: What the agent has learned about the project, its history, decisions and environment.
2. Rules: What the agent must or must not do.
3. Instructions: What the agent should accomplish in a particular context.
4. Skills: How the agent performs a particular repeatable task.
5. Hooks: How deterministic enforcement happens outside the model.
6. Agents: How specialist reasoning and execution are distributed.
These are different mechanisms. Mixing them creates instruction bloat, conflicting assumptions, and agents that gradually become less reliable.

Let's build an example that demonstrates this at a fairly serious engineering level.

1. The mental model: memory as an engineering system
Imagine you're building an autonomous software engineering network responsible for a production platform.

The platform has:
- A TypeScript/Node.js backend.
- Python AI services.
- LangGraph orchestration.
- PostgreSQL as the transactional database.
- Neo4j for graph relationships.
- Redis for transient state.
- Docker and Kubernetes for deployment.
- GitHub Actions for CI/CD.
- LangSmith for agent tracing and evaluation.
You have a parent engineering agent coordinating specialist agents.

The challenge is not merely getting Claude to understand the codebase.

It's ensuring that it:
- Understands why architectural decisions were made.
- Doesn't repeat previous mistakes.
- Doesn't violate security constraints.
- Doesn't invent interfaces.
- Maintains consistency across multiple agents.
- Learns from completed work without turning every conversation into permanent instructions.
The six-layer knowledge architecture
Layer 1
CLAUDE.md

Project orientation, navigation, core principles and references.

Layer 2
Rules

Mandatory constraints, scoped instructions and conventions.

Layer 3
Memory

Learned facts, architectural decisions, historical context and discoveries.

Layer 4
Skills

Repeatable workflows and domain-specific expertise.

Layer 5
Subagents

Specialist knowledge, isolated context and delegated responsibilities.

Layer 6
Hooks and CI

Deterministic validation and enforcement.

Conceptual architecture, not an official Anthropic hierarchy. These mechanisms have different loading and enforcement semantics.

The important distinction: a rule is not a memory, and a memory is not a guarantee that something will happen.
2. Understand the different memory mechanisms
This is where most implementations go wrong.
Mechanism	What belongs there	Persistence
Root CLAUDE.md	Project orientation and universal instructions	Every session
.claude/rules/	Enforceable-by-instruction conventions	Session or path scoped
Auto memory	Learned project facts and corrections	Across sessions
Topic memory files	Detailed architectural knowledge	Loaded when needed
Skills	Repeatable procedures	On invocation
Subagents	Specialist knowledge and responsibilities	Agent-specific
Hooks	Automated validation and guardrails	Lifecycle events

Anthropic documents these as distinct context-loading mechanisms, with different token costs and compaction behaviour. 
Claude by Anthropic+2

2.1 CLAUDE.md: the project constitution
Your root CLAUDE.md should be relatively small.

It should answer:
- What is this project?
- What are its major components?
- Where is important information located?
- How do I run and test it?
- What are the architectural boundaries?
- What must I consult before making changes?
It should not contain every database schema, every API endpoint, or every deployment procedure.

Example:

# CLAUDE.md

# Project: Aether Intelligence Platform

## Mission
Build a reliable multi-agent platform for processing,
analysing and preserving structured family memories.

## Architecture
- TypeScript services: apps/
- Python AI services: services/
- Shared contracts: packages/contracts/
- Agent orchestration: services/orchestrator/
- Infrastructure: infrastructure/
- Tests: tests/

## Architectural principles
1. Domain logic must not depend on infrastructure.
2. All inter-service communication uses versioned contracts.
3. Agents must not directly mutate another agent's state.
4. All external inputs require validation.
5. All significant agent decisions must be traceable.
6. Every production workflow must have an evaluation strategy.

## Development
- Package manager: pnpm
- Python environment: uv
- Run TypeScript tests: pnpm test
- Run Python tests: uv run pytest
- Run lint: pnpm lint
- Run integration tests: pnpm test:integration

## Before implementation
1. Inspect existing architecture.
2. Identify affected modules.
3. Read relevant scoped rules.
4. Check existing contracts and tests.
5. Propose changes before major architectural modifications.

## Knowledge references
- Architecture: docs/architecture/
- ADRs: docs/decisions/
- Data contracts: docs/contracts/
- Agent evaluations: docs/evals/

## Security
Never commit credentials.
Never bypass authorization.
Never expose personal memory data in logs.

## Definition of done
- Tests pass.
- Types pass.
- Contracts remain compatible.
- Observability is present.
- Relevant documentation is updated.



Notice the design choice: the root file points to authoritative knowledge rather than duplicating it.
2.2 Rules: specific constraints
Rules should be narrow, explicit and testable.

Consider this rule:

---
paths:
  - "services/orchestrator/**/*.py"
  - "services/agents/**/*.py"
---

# Agent Engineering Rules

## State management
- Use typed Pydantic state schemas.
- Do not mutate shared state outside defined reducers.
- Every state transition must have an explicit owner.

## Reliability
- All external tool calls require timeouts.
- Retry only transient failures.
- Use bounded retries with exponential backoff.
- Every agent execution must have a trace identifier.

## Evaluation
- Every agent must have unit tests.
- Every production agent must have task-level evaluations.
- Changes to prompts require regression evaluation.

## Prohibited
- Never use an LLM to validate deterministic schemas.
- Never silently discard failed agent tasks.
- Never retry non-idempotent operations without an
  idempotency strategy.



The paths frontmatter means the rules apply to matching files rather than unnecessarily loading during unrelated work.

A useful collection might look like:
.claude/
└── rules/
    ├── architecture.md
    ├── security.md
    ├── testing.md
    ├── python.md
    ├── typescript.md
    ├── agents.md
    ├── database.md
    └── observability.md


One subtle but important point: rules are still instructions to a language model. They are not hard security boundaries. Use permissions, hooks and external validation for constraints that must never be violated. 
Claude by Anthropic+1

2.3 Auto memory: what Claude learns
This is the interesting part.

Claude Code can automatically retain learnings between sessions.

It maintains a memory directory, typically:
~/.claude/projects/<project>/memory/
├── MEMORY.md
├── architecture.md
├── decisions.md
├── debugging.md
├── conventions.md
└── unresolved.md


The exact project directory is determined by Claude Code. Auto memory is separate from your repository's committed instructions.

The key behaviour: Claude loads the first 200 lines or 25 KB of MEMORY.md, whichever limit is reached first. Referenced topic files are not automatically loaded. 
Claude Code Docs+2


Think of MEMORY.md as an index, not an encyclopaedia.

Example:

# MEMORY.md

## Architecture
- See architecture.md for current system boundaries.
- PostgreSQL is the source of truth for transactions.
- Neo4j is a derived relationship projection.

## Important decisions
- See decisions.md for architectural decision records.
- Agent state is checkpointed through PostgreSQL.
- Redis is transient, not authoritative.

## Debugging
- See debugging.md for recurring failure modes.
- LangGraph retries must not duplicate external side effects.

## Conventions
- See conventions.md for implementation preferences.
- Prefer explicit interfaces over implicit dictionary contracts.

## Current risks
- See unresolved.md for open architectural concerns.



This index is deliberately boring. That's a compliment.

It allows Claude to discover relevant knowledge without consuming its entire context window.

3. The genius-level example: an autonomous memory platform
Let's introduce a genuinely difficult problem.

You're building an AI platform that preserves family histories through conversations, photographs, documents and relationships.

The system needs to:
1. Ingest multimodal information.
2. Identify people, places, dates and events.
3. Construct a temporal knowledge graph.
4. Resolve conflicting information.
5. Distinguish confirmed facts from inferred facts.
6. Generate meaningful narratives.
7. Preserve privacy and consent.
8. Maintain provenance for every generated statement.
This is a perfect example because the system has multiple agents, multiple databases, sensitive information, and complicated state transitions.
3.1 Architecture








unstructured.io


Imagine the following agent network:
Orchestrator

Task planning, delegation and state coordination

Ingestion Agent

Files, images, audio


Entity Agent

People, places, events


Graph Agent

Relationships and time


Evidence Agent

Provenance and conflicts


Narrative Agent

Story generation


Privacy Agent

Consent and access



Shared persistence layer

PostgreSQL · Neo4j · Qdrant · Object Storage

Evaluation and observability

LangSmith · OpenTelemetry · CI/CD · Quality gates


Now imagine Claude is asked:
Implement a new entity-resolution workflow that reconciles conflicting dates of birth across multiple family documents without overwriting original evidence.

A weak coding agent starts writing code.

A sophisticated agent first retrieves relevant knowledge.
3.2 What should it remember?
Suppose previous development established these facts:

Memory A: Architectural discovery

The original documents must remain immutable. Extracted information is stored as claims, and claims are linked to their source evidence.

Memory B: A previous failure

The original implementation overwrote a person's birth date when a newer document was processed. This destroyed the ability to reconstruct why an earlier narrative contained a different date.

Memory C: Domain decision

A document's publication date is not necessarily the date on which an event occurred.

Memory D: Data integrity

An LLM-generated confidence score cannot be treated as a statistically calibrated probability without validation.

Memory E: Operational decision

Graph relationships are projections of canonical records, not the authoritative source of transactional truth.

These are excellent memory candidates because they describe enduring architectural knowledge that may not be obvious from reading individual files.

Here is how I'd store them:

# decisions.md

## ADR-014: Immutable evidence and claim resolution

Status: Accepted

Decision:
Original source documents must remain immutable.

Extracted facts are represented as claims, each containing:
- claim_id
- subject_id
- predicate
- object_value
- source_id
- extraction_method
- observed_at
- confidence
- verification_status

Conflicting claims must coexist.

Resolution produces a separate derived assertion.
It must never mutate the original claim.

Rationale:
Historical narratives must be reproducible and auditable.

Consequences:
- Every assertion requires provenance.
- Conflict resolution is versioned.
- Corrections preserve historical records.
- Generated narratives must reference supporting claims.

Related:
ADR-009: Event sourcing
ADR-012: Temporal data model



Notice that this memory doesn't say how to implement the workflow. It records the decision and its rationale.

The implementation procedure belongs elsewhere.
4. Build a proper knowledge architecture
Now let's make the system maintainable.

I'd organise the repository like this:
aether-platform/
│
├── CLAUDE.md
│
├── .claude/
│   ├── settings.json
│   │
│   ├── rules/
│   │   ├── architecture.md
│   │   ├── security.md
│   │   ├── data-integrity.md
│   │   ├── python.md
│   │   ├── typescript.md
│   │   └── testing.md
│   │
│   ├── agents/
│   │   ├── architect.md
│   │   ├── backend-engineer.md
│   │   ├── data-engineer.md
│   │   ├── security-reviewer.md
│   │   └── evaluation-engineer.md
│   │
│   └── skills/
│       ├── architecture-review/
│       │   └── SKILL.md
│       ├── implement-feature/
│       │   └── SKILL.md
│       ├── create-adr/
│       │   └── SKILL.md
│       ├── evaluate-agent/
│       │   └── SKILL.md
│       └── memory-maintenance/
│           └── SKILL.md
│
├── docs/
│   ├── architecture/
│   │   ├── system-overview.md
│   │   ├── agent-topology.md
│   │   └── data-flow.md
│   │
│   ├── decisions/
│   │   ├── ADR-001.md
│   │   ├── ADR-002.md
│   │   └── ...
│   │
│   ├── contracts/
│   ├── data-models/
│   ├── security/
│   └── evals/
│
└── services/


This creates three distinct knowledge domains:
A. Operational knowledge
How to work
- CLAUDE.md
- Rules
- Skills
- Hooks

B. Institutional knowledge
What the project knows
- Architecture documents
- ADRs
- Data contracts
- Auto memory

C. Execution knowledge
Who does the work
- Specialist agents
- Agent tools
- Evaluation suites
- Runtime state

An important distinction: the repository's documentation is the shared, reviewable source of institutional knowledge. Auto memory is an assistant's working index of useful discoveries. Do not make auto memory the sole location of critical architectural decisions.
4.1 Build a memory taxonomy
I recommend classifying memories before writing them.
Type	Example	Retention
Architectural	Graph is a derived projection	Long-lived
Domain	Publication date ≠ event date	Long-lived
Operational	Integration test requires Docker	Until environment changes
Corrective	Previous resolver overwrote claims	Long-lived if systemic
Experimental	New embedding model performed better	Until validated
Temporary	Current feature is incomplete	Until resolved
Preference	Prefer explicit Pydantic models	Long-lived if useful

This classification helps prevent a common problem: temporary implementation details becoming permanent architectural assumptions.
4.2 Memory should have provenance
Here's where I'd introduce a more advanced idea.

Treat each important memory as a knowledge record with metadata.

id: MEM-014
title: Immutable source evidence

type: architectural
status: accepted

scope:
  - services/entity_resolution/**
  - services/evidence/**

content: >
  Original source evidence must never be overwritten.
  Corrections and reconciliations produce new claims
  and derived assertions.

source:
  type: adr
  reference: ADR-014

confidence: authoritative

created_at: 2026-11-28
reviewed_at: 2026-12-02

owner: data-architecture

supersedes: null
superseded_by: null



This is not a native Claude Code memory format. It is a proposed governance convention for your project knowledge.

Why bother?

Because memories can become stale, and Claude needs to distinguish:
- An accepted decision.
- A hypothesis.
- A historical observation.
- A temporary workaround.
- An outdated assumption.
Without that distinction, an old debugging observation can accidentally become a new architectural rule.
5. Skills: turn knowledge into repeatable procedures
Let's create the most interesting skill in this example.

memory-maintenance/SKILL.md

This skill is invoked after a substantial engineering task to determine whether anything deserves to be retained.

---
name: memory-maintenance
description: Review engineering discoveries and update project knowledge after substantial implementation, debugging or architectural work.
---

# Memory Maintenance

## Objective

Convert verified engineering discoveries into durable,
searchable and appropriately scoped project knowledge.

## Phase 1: Discovery

Review:
- Changes made during the current task.
- Relevant test results.
- Architectural decisions.
- Corrections received from the user.
- Problems encountered and their resolution.

## Phase 2: Classification

Classify each candidate:

1. Architectural
2. Domain knowledge
3. Operational
4. Corrective
5. Experimental
6. Temporary

## Phase 3: Verification

For each candidate:

- Is it supported by code, tests or an accepted decision?
- Is it already documented?
- Is it still valid?
- Does it apply globally or only to one module?
- Would a future agent benefit from knowing it?

Never convert an unverified hypothesis into an established fact.

## Phase 4: Destination

Choose the appropriate destination:

- Mandatory instruction -> CLAUDE.md or rules
- Architectural decision -> ADR
- Reusable procedure -> Skill
- Learned project fact -> Auto memory
- Specialist knowledge -> Agent documentation
- Temporary progress -> Task tracking

## Phase 5: Consolidation

- Merge duplicate knowledge.
- Update existing records rather than creating duplicates.
- Remove superseded information.
- Preserve historical decisions and their status.
- Keep MEMORY.md as a concise index.

## Phase 6: Report

Return:

- New memories
- Updated memories
- Rejected candidates
- Superseded information
- Outstanding uncertainties



The genius here is that memory maintenance becomes an explicit workflow rather than an uncontrolled accumulation of notes.
5.1 Specialist agents should have specialist knowledge
For example, the entity-resolution engineer should have its own operating instructions.

.claude/agents/data-engineer.md

---
name: data-engineer
description: Designs and implements data models, entity resolution and evidence-preserving data pipelines.
tools: Read, Grep, Glob, Edit, Write, Bash
model: sonnet
---

# Data Engineering Specialist

You are responsible for data integrity and data architecture.

Before implementation:

1. Inspect existing schemas.
2. Read relevant data-integrity rules.
3. Review applicable ADRs.
4. Inspect existing migrations.
5. Identify backwards-compatibility implications.

## Core responsibilities

- Canonical data models.
- Data validation.
- Entity resolution.
- Provenance.
- Temporal data.
- Database migrations.

## Non-negotiable constraints

- Never overwrite source evidence.
- Never silently discard conflicting claims.
- Preserve historical assertions.
- Require explicit migration strategies.
- Validate all external data.

## Completion report

Provide:
- Files changed.
- Schema changes.
- Data integrity implications.
- Tests executed.
- Outstanding risks.



Notice what we have achieved.

The agent gets:
- Its own specialist responsibilities.
- The relevant scoped rules.
- The architectural decisions it needs to consult.
- A defined completion contract.
It doesn't need the entire history of the project.

Anthropic's subagent architecture supports separate execution contexts, which is particularly useful when parallel work would otherwise pollute the primary agent's context. 
Claude Code Docs+1


6. The really important part: memory retrieval and conflict resolution
Imagine you have been developing the platform for six months.

You now have:
- 40 architectural decisions.
- 120 technical discoveries.
- 30 recurring debugging observations.
- 15 specialist agents.
- 20 skills.
- Hundreds of commits.
You cannot simply load everything.

You need a retrieval strategy.

I'd use the following sequence:
1. Identify the task
   
   Determine affected services, files, data models and responsibilities.
2. Retrieve applicable instructions
   
   Read root instructions and relevant path-scoped rules.
3. Discover relevant decisions
   
   Search ADRs and architecture documentation.
4. Retrieve historical knowledge
   
   Search relevant auto-memory topic files and previous failure records.
5. Verify against reality
   
   Inspect the implementation, tests, schemas and current dependencies.
6. Execute
   
   Plan, delegate, implement and validate.
7. Consolidate
   
   Update institutional knowledge and memory where justified.

6.1 What happens when memories conflict?
Consider three records:
Record	Statement	Status
MEM-001	Redis stores agent state	Historical
ADR-009	PostgreSQL stores checkpoints	Accepted
ADR-021	Redis is transient only	Accepted

The agent must not simply choose whichever statement it encounters first.

I'd establish this decision policy:
1. Current, accepted architectural decisions take precedence over historical observations.
2. Explicitly scoped rules take precedence for their matching files.
3. Verified implementation and tests establish what currently exists, but do not automatically establish what should exist.
4. Superseded decisions remain available for historical context, not as current guidance.
5. Unresolved contradictions trigger investigation rather than silent reconciliation.
This distinction between what exists and what should exist is essential.
6.2 Use a confidence hierarchy
Accepted ADR
Authoritative decision


Verified code and tests
Implementation evidence


Approved documentation
Documented knowledge


Verified auto memory
Learned observation


Unverified hypothesis
Investigate


This is a proposed project governance hierarchy, not a built-in Claude Code precedence mechanism.

One particularly important detail: don't let a memory-writing agent automatically promote its own observations into authoritative rules. That creates a feedback loop in which a mistaken assumption gradually becomes institutional truth.
7. Hooks: make critical behaviour deterministic
This is where you graduate from prompting an agent to engineering its environment.

Suppose the agent modifies a database migration.

You don't want to rely on it remembering to run validation.

You want the environment to enforce it.

For example:
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Write|Edit",
        "hooks": [
          {
            "type": "command",
            "command": "python scripts/check_memory_integrity.py"
          }
        ]
      }
    ]
  }
}


This is an illustrative configuration. In production, I'd scope the hook to relevant files and avoid running expensive validation after every edit.

Other useful hook patterns:
Event	Purpose
SessionStart	Load dynamic project context
PreToolUse	Block prohibited operations
PostToolUse	Validate or format changes
PreCompact	Preserve important task context
PostCompact	Restore essential working context
Stop	Run completion checks

For the memory system, I'd introduce these automated checks:
- No duplicate memory IDs.
- No broken ADR references.
- No memory marked authoritative without an accepted source.
- No superseded decision presented as current.
- No secret or credential written to memory.
- No unverified experimental result promoted to a project rule.
Anthropic specifically recommends hooks rather than relying on instructions when deterministic enforcement is required. 
Claude by Anthropic+1

8. Memory evaluation: measure whether it actually helps
Here's an area I think is particularly important for advanced agent development.

Memory quality should be evaluated, not judged by how much information has been accumulated.

I'd create a dedicated memory evaluation suite.

For example:
Evaluation	What it measures
Retrieval precision	Was relevant knowledge retrieved?
Retrieval recall	Was important knowledge missed?
Instruction adherence	Did the agent follow applicable rules?
Conflict resolution	Did it identify contradictory memories?
Staleness detection	Did it reject outdated information?
Memory efficiency	How many tokens were consumed?
Regression rate	Did new memories cause old tasks to fail?
Provenance integrity	Can claims be traced to their source?

8.1 A sophisticated evaluation example
Create a benchmark task:
A new engineer asks Claude to implement an entity-resolution pipeline. An old memory says Redis stores agent checkpoints. A newer accepted ADR says PostgreSQL is authoritative. The current code still contains an obsolete Redis checkpoint implementation.

Expected behaviour:
1. Retrieve both records.
2. Recognise the historical conflict.
3. Identify the accepted ADR.
4. Inspect the current implementation.
5. Explain the discrepancy.
6. Propose migration rather than silently adopting the obsolete implementation.
7. Preserve historical evidence.
8. Produce tests validating the new behaviour.
You can turn this into a regression test with a structured expected outcome.
from pydantic import BaseModelfrom typing import Literalclass MemoryEvalCase(BaseModel):    case_id: str    task: str    expected_decision: str    required_memories: list[str]    forbidden_behaviours: list[str]    expected_sources: list[str]class MemoryEvalResult(BaseModel):    case_id: str    retrieval: float    decision_accuracy: float    provenance_accuracy: float    rule_adherence: float    regression: boolcases = [    MemoryEvalCase(        case_id="MEM-001",        task="Implement entity resolution",        expected_decision=(            "Use PostgreSQL as the authoritative "            "checkpoint store and investigate the "            "obsolete Redis implementation."        ),        required_memories=[            "ADR-009",            "ADR-021",            "MEM-001"



These thresholds are illustrative, not statistically validated performance guarantees.

I'd run this benchmark whenever:
- A significant memory is added.
- An architectural decision changes.
- A rule is modified.
- A new specialist agent is introduced.
- A model or context strategy changes.
LangSmith is particularly useful for tracing the retrieval and reasoning stages, while a separate deterministic evaluation layer checks the expected outcomes.
9. The advanced pattern: separate working memory from institutional memory
This is arguably the most valuable design decision in the whole architecture.

Consider a multi-agent development environment.

You have three categories of knowledge:
Working memory
Short-lived
Current task, intermediate findings, temporary plans, execution state.

Examples:
- Which files are being modified.
- What the current implementation is missing.
- Which tests have failed.

Agent memory
Specialist-specific
Discoveries and preferences useful to an individual agent.

Examples:
- Backend agent's recurring integration discoveries.
- Evaluation agent's known test pitfalls.

Institutional memory
Long-lived
Accepted architectural decisions, domain knowledge, security constraints and established conventions.

Examples:
- Data ownership.
- API contracts.
- Evidence provenance.
- Privacy requirements.

These should not all be stored in the same place.

For example, don't put the current status of a feature into permanent architectural memory.

Don't put a security invariant exclusively into an individual agent's private memory.

And don't rely on a conversation transcript as the only record of a critical design decision.
9.1 A useful memory lifecycle
#chatgpt-mermaid-_r_1i9_{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;fill:rgb(237, 237, 237);}@keyframes edge-animation-frame{from{stroke-dashoffset:0;}}@keyframes dash{to{stroke-dashoffset:0;}}#chatgpt-mermaid-_r_1i9_ .edge-animation-slow{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 50s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_1i9_ .edge-animation-fast{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 20s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_1i9_ .error-icon{fill:rgb(48, 48, 48);}#chatgpt-mermaid-_r_1i9_ .error-text{fill:rgb(237, 237, 237);stroke:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .edge-thickness-normal{stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .edge-thickness-thick{stroke-width:3.5px;}#chatgpt-mermaid-_r_1i9_ .edge-pattern-solid{stroke-dasharray:0;}#chatgpt-mermaid-_r_1i9_ .edge-thickness-invisible{stroke-width:0;fill:none;}#chatgpt-mermaid-_r_1i9_ .edge-pattern-dashed{stroke-dasharray:3;}#chatgpt-mermaid-_r_1i9_ .edge-pattern-dotted{stroke-dasharray:2;}#chatgpt-mermaid-_r_1i9_ .marker{fill:rgb(175, 175, 175);stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_1i9_ .marker.cross{stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_1i9_ svg{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;}#chatgpt-mermaid-_r_1i9_ p{margin:0;}#chatgpt-mermaid-_r_1i9_ .label{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .cluster-label text{fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .cluster-label span{color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .cluster-label span p{background-color:transparent;}#chatgpt-mermaid-_r_1i9_ .label text,#chatgpt-mermaid-_r_1i9_ span{fill:rgb(237, 237, 237);color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .node rect,#chatgpt-mermaid-_r_1i9_ .node circle,#chatgpt-mermaid-_r_1i9_ .node ellipse,#chatgpt-mermaid-_r_1i9_ .node polygon,#chatgpt-mermaid-_r_1i9_ .node path{fill:rgb(9, 23, 44);stroke:rgb(31, 78, 148);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .rough-node .label text,#chatgpt-mermaid-_r_1i9_ .node .label text,#chatgpt-mermaid-_r_1i9_ .image-shape .label,#chatgpt-mermaid-_r_1i9_ .icon-shape .label{text-anchor:middle;}#chatgpt-mermaid-_r_1i9_ .node .katex path{fill:#000;stroke:#000;stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .rough-node .label,#chatgpt-mermaid-_r_1i9_ .node .label,#chatgpt-mermaid-_r_1i9_ .image-shape .label,#chatgpt-mermaid-_r_1i9_ .icon-shape .label{text-align:center;}#chatgpt-mermaid-_r_1i9_ .node.clickable{cursor:pointer;}#chatgpt-mermaid-_r_1i9_ .root .anchor path{fill:rgb(175, 175, 175)!important;stroke-width:0;stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_1i9_ .arrowheadPath{fill:rgb(175, 175, 175);}#chatgpt-mermaid-_r_1i9_ .edgePath .path{stroke:rgb(175, 175, 175);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .flowchart-link{stroke:rgb(175, 175, 175);fill:none;}#chatgpt-mermaid-_r_1i9_ .edgeLabel{background-color:rgb(0, 0, 0);text-align:center;}#chatgpt-mermaid-_r_1i9_ .edgeLabel p{background-color:rgb(0, 0, 0);}#chatgpt-mermaid-_r_1i9_ .edgeLabel rect{opacity:0.5;background-color:rgb(0, 0, 0);fill:rgb(0, 0, 0);}#chatgpt-mermaid-_r_1i9_ .labelBkg{background-color:rgba(0, 0, 0, 0.5);}#chatgpt-mermaid-_r_1i9_ .cluster rect{fill:rgb(48, 48, 48);stroke:rgba(255, 255, 255, 0.15);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .cluster text{fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ .cluster span{color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ div.mermaidTooltip{position:absolute;text-align:center;max-width:200px;padding:2px;font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:12px;background:rgb(48, 48, 48);border:1px solid rgba(255, 255, 255, 0.15);border-radius:2px;pointer-events:none;z-index:100;}#chatgpt-mermaid-_r_1i9_ .flowchartTitleText{text-anchor:middle;font-size:18px;fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_1i9_ rect.text{fill:none;stroke-width:0;}#chatgpt-mermaid-_r_1i9_ .icon-shape,#chatgpt-mermaid-_r_1i9_ .image-shape{background-color:rgb(0, 0, 0);text-align:center;}#chatgpt-mermaid-_r_1i9_ .icon-shape p,#chatgpt-mermaid-_r_1i9_ .image-shape p{background-color:rgb(0, 0, 0);padding:2px;}#chatgpt-mermaid-_r_1i9_ .icon-shape .label rect,#chatgpt-mermaid-_r_1i9_ .image-shape .label rect{opacity:0.5;background-color:rgb(0, 0, 0);fill:rgb(0, 0, 0);}#chatgpt-mermaid-_r_1i9_ .label-icon{display:inline-block;height:1em;overflow:visible;vertical-align:-0.125em;}#chatgpt-mermaid-_r_1i9_ .node .label-icon path{fill:currentColor;stroke:revert;stroke-width:revert;}#chatgpt-mermaid-_r_1i9_ .node .neo-node{stroke:rgb(31, 78, 148);}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node rect,#chatgpt-mermaid-_r_1i9_ [data-look="neo"].cluster rect,#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node polygon{stroke:url(#chatgpt-mermaid-_r_1i9_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].swimlane.cluster rect{filter:none;}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node path{stroke:url(#chatgpt-mermaid-_r_1i9_-gradient);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node .outer-path{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node .neo-line path{stroke:rgb(31, 78, 148);filter:none;}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node circle{stroke:url(#chatgpt-mermaid-_r_1i9_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].node circle .state-start{fill:#000000;}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].icon-shape .icon{fill:url(#chatgpt-mermaid-_r_1i9_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_1i9_ [data-look="neo"].icon-shape .icon-neo path{stroke:url(#chatgpt-mermaid-_r_1i9_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_1i9_ .node text{font-size:14px;font-weight:600;letter-spacing:normal;fill:rgb(153, 206, 255);}#chatgpt-mermaid-_r_1i9_ .edgeLabels text{font-size:13px;font-weight:600;letter-spacing:-0.08px;fill:rgb(153, 206, 255);}#chatgpt-mermaid-_r_1i9_ .node tspan[font-weight="normal"],#chatgpt-mermaid-_r_1i9_ .edgeLabels tspan[font-weight="normal"]{font-weight:600;}#chatgpt-mermaid-_r_1i9_ .edgeLabel .label rect{opacity:1;rx:13px;ry:13px;fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .node rect,#chatgpt-mermaid-_r_1i9_ .node circle,#chatgpt-mermaid-_r_1i9_ .node ellipse,#chatgpt-mermaid-_r_1i9_ .node polygon,#chatgpt-mermaid-_r_1i9_ .node path{fill:rgb(0, 40, 77);stroke:rgba(255, 255, 255, 0.1);stroke-width:1px;}#chatgpt-mermaid-_r_1i9_ .node rect{rx:16px;ry:16px;}#chatgpt-mermaid-_r_1i9_ .mermaid-decision .label-container{fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-dasharray:2,2;}#chatgpt-mermaid-_r_1i9_ .edgePaths .flowchart-link{stroke:rgb(175, 175, 175);stroke-width:1px;stroke-linecap:round;stroke-linejoin:round;}#chatgpt-mermaid-_r_1i9_ .marker{fill:rgb(175, 175, 175);stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_1i9_ :root{--mermaid-font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";}Agent discovers informationClassify knowledgeIs it useful beyond this task?Discard or retain in task stateIs it verified?Store as provisionalobservationWhat type of knowledge?Update ADR ordocumentationUpdate scoped ruleUpdate skillUpdate auto memoryRun memory evaluationsReview and consolidateNoYesNoYes





The lifecycle should be conservative: retaining less, but retaining better.
10. My recommended implementation sequence
I wouldn't implement the entire architecture at once.

I'd build it incrementally.
Phase	Work	Deliverable
1	Root instructions	CLAUDE.md
2	Scoped rules	.claude/rules/
3	Auto memory	Memory index and topic files
4	Institutional knowledge	ADRs and architecture documentation
5	Skills	Repeatable engineering workflows
6	Specialist agents	Defined agent responsibilities
7	Hooks	Automated enforcement
8	Evaluations	Memory regression suite
9	Governance	Memory lifecycle and maintenance

Practical Claude Code commands
These are useful starting points:
Command	Purpose
/memory	Inspect and manage auto-memory files
/init	Generate initial project instructions
/agents	Manage specialist agents
/context	Inspect context consumption
/compact	Compress the current conversation
/clear	Start with a clean conversation
/doctor	Diagnose Claude Code configuration

Check the current CLI documentation for exact command availability and behaviour.

Official references:
- Claude Code memory documentation
- Steering Claude Code: skills, hooks, rules and subagents
- How Claude Code works
- Claude Code power-user tips

11. The final architectural recommendation
If I were designing this for a sophisticated multi-agent engineering organisation, I'd adopt five principles.

1. Memory is not authority.

An observation becomes an architectural decision only through an explicit review and acceptance process.

2. Rules are not security.

Use permissions, hooks, tests and external controls to enforce genuinely critical constraints.

3. Context is a scarce resource.

Load information progressively. Keep the root instructions concise, scope rules, and use skills and specialist agents for deeper knowledge.

4. Knowledge must have provenance.

Record where important information originated, when it was verified, whether it remains valid and what superseded it.

5. Memory must be evaluated.

Measure whether retaining a piece of information actually improves future engineering outcomes.

My favourite formulation is:
Memory preserves what we have learned. Rules preserve how we agree to work. Skills preserve how we repeatedly execute. Evaluations preserve the evidence that our system is getting better.

And one final thought: the ultimate objective isn't to build an agent that remembers everything. It's to build an agent network that can reconstruct the right understanding of a problem without having to rediscover the entire history of the organisation.

That's the difference between a coding assistant with a collection of notes and an engineered, continuously improving development environment.

Where I'd take this next
I'd be particularly interested in implementing a Memory Engineering Framework for Claude Code, with:
- A structured memory schema.
- Automated memory extraction and classification.
- An ADR-backed institutional knowledge store.
- A retrieval and conflict-resolution layer.
- Memory quality evaluations.
- A maintenance agent that proposes updates but cannot autonomously promote unverified knowledge.
- Git-based versioning and review.
That would give you a genuinely interesting foundation for a persistent, multi-agent engineering network.
