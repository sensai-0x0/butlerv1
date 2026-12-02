**Butler Engineering Intelligence Foundation**

## **Technical Architecture and Implementation Specification**

**Version:** 1.0
**Date:** 2 December 2026
**Repository:** `sensai-0x0/butlerv1`
**Status:** Proposed implementation specification

---

## **1. Executive summary**

Build a shared, evidence-backed engineering intelligence layer for Butler’s Claude Code development environment.

The system captures engineering experiences, reflects on completed work, proposes reusable knowledge, and makes approved knowledge available to all authorised engineering agents.

Two architectural decisions are binding:

1. All engineering agents share one institutional memory.
2. Permanent knowledge promotion requires human approval.

⠀
The system is not an autonomous self-modifying agent framework. It is a governed knowledge infrastructure that makes engineering agents progressively more effective.

### **Objectives**

* Preserve engineering experiences.
* Retrieve relevant historical decisions and failures.
* Improve task planning through historical context.
* Identify recurring technical problems.
* Convert failures into regression tests.
* Propose improvements to rules, skills and architecture.
* Measure agent performance over time.
* Preserve provenance and historical decisions.
* Require human approval for permanent knowledge changes.
### **Non-goals for v1**

* Autonomous modification of permanent rules.
* Autonomous ADR approval.
* Shared customer and engineering memory.
* Distributed multi-node memory.
* Mandatory vector database.
* Autonomous fine-tuning.
* Generic autonomous code deployment.
---

## **2. Architectural decisions**

|  **Concern**  |  **Decision**  | 
|---|---|
|  Memory sharing  |  Shared institutional memory  |
|  Knowledge promotion  |  Human approval  |
|  Primary language  |  Python 3.12+  |
|  Domain validation  |  Pydantic v2  |
|  Persistence  |  PostgreSQL (superseded SQLite; see ADR-0011)  |
|  Search  |  Postgres `tsvector` prefilter + BM25 (superseded FTS5)  |
|  Migrations  |  Alembic or equivalent versioned migration system  |
|  CLI  |  Typer  |
|  Testing  |  pytest, Hypothesis  |
|  Code quality  |  Ruff, mypy  |
|  Agent interface  |  Claude Code native configuration  |
|  Governance  |  Human-reviewed promotion  |
|  Evaluation  |  Deterministic and model-based  |
|  Traceability  |  Git, test and source references  |
Use repository interfaces to isolate persistence from domain logic.

Do not introduce LangGraph, Qdrant, FalkorDB or Neo4j until demonstrated requirements justify them.

---

## **3. Memory taxonomy**

All memory has the scope `engineering_shared`.

Memory type and memory status are independent fields.

|  **Type**  |  **Definition**  |  **Destination**  | 
|---|---|---|
|  Episodic  |  Specific engineering experience  |  Experience ledger  |
|  Semantic  |  Verified general knowledge  |  Knowledge repository  |
|  Procedural  |  Repeatable engineering method  |  Skill  |
|  Normative  |  Accepted engineering constraint  |  Rule or ADR  |
|  Hypothesis  |  Unverified explanation  |  Candidate repository  |
|  Task state  |  Temporary execution context  |  Session checkpoint  |
### **Memory invariants**

* Every approved record has provenance.
* Every verified finding has evidence.
* Hypotheses are never presented as established facts.
* Historical versions are retained.
* Supersession does not delete history.
* All permanent changes are reversible.
* Customer workflow information is excluded.
* Credentials and secrets are prohibited.
---

## **4. Repository structure**

```
butlerv1/
├── AGENTS.md
├── CLAUDE.md
│
├── .agents/
│   ├── rules/
│   ├── hooks/
│   └── skills/
│       ├── butler-contracts/
│       ├── butler-tool-registry/
│       ├── butler-bridge-dev/
│       ├── butler-macos-dev/
│       ├── butler-chrome-dev/
│       ├── butler-verify-gate/
│       ├── butler-context-retrieval/
│       ├── butler-session-reflection/
│       ├── butler-memory-curation/
│       ├── butler-adr-lifecycle/
│       ├── butler-regression-learning/
│       ├── butler-agent-evaluation/
│       ├── butler-security-audit/
│       └── butler-task-planning/
│
├── .claude/
│   ├── settings.json
│   ├── agents/
│   ├── rules/
│   └── hooks/
│
├── engineering-intelligence/
│   ├── pyproject.toml
│   ├── README.md
│   ├── schemas/
│   ├── fixtures/
│   ├── tests/
│   ├── scripts/
│   └── src/butler_intelligence/
│       ├── domain/
│       ├── application/
│       ├── storage/
│       │   ├── repositories/
│       │   └── migrations/
│       ├── ingestion/
│       ├── retrieval/
│       ├── evaluation/
│       └── governance/
│
├── docs/
│   └── engineering-intelligence/
│       ├── architecture.md
│       ├── memory-model.md
│       ├── governance.md
│       ├── retrieval.md
│       ├── evaluation.md
│       ├── adr/
│       └── operations/
│
├── shared/
│   ├── schemas/
│   └── bridge/
│
└── core/
    ├── macos/
    └── chrome/
```

Existing directories and skills must be preserved.

Before implementation, reconcile the ignored `plans/` directory and resolve stale documentation references. Do not create duplicate authoritative copies of existing skills.

---

## **5. Claude Code agent network**

The orchestrator is the primary Claude Code session.

Eight specialist agents:

|  **Agent**  |  **Responsibility**  | 
|---|---|
|  architect  |  System design, ADRs and integration  |
|  macos-engineer  |  Swift and macOS  |
|  chrome-engineer  |  Chrome MV3 and TypeScript  |
|  bridge-engineer  |  IPC and shared contracts  |
|  security-reviewer  |  Independent security auditing  |
|  learning-engineer  |  Reflection and memory candidates  |
|  evaluation-engineer  |  Benchmarks and regression  |
|  ux-reviewer  |  Accessibility and user experience  |
### **Authority**

* All authorised agents may retrieve approved institutional knowledge.
* Agents may capture experiences and propose findings.
* Specialists may only write within assigned ownership boundaries.
* Reviewers are read-only.
* No agent can approve permanent knowledge.
* No agent can independently change evaluation expectations.
* Human maintainers control permanent knowledge, rule and ADR approval.
### **Required agent workflow**

1. Retrieve relevant institutional context.
2. Establish task scope.
3. Check module ownership.
4. Plan implementation.
5. Execute.
6. Verify.
7. Produce completion report.
8. Submit reflection evidence.
9. Request independent review.

⠀
Every specialist must report changed files, decisions, evidence, tests, risks and proposed memory candidates.

---

## **6. Skills**

Preserve the six existing skills and add eight.

|  **Skill**  |  **Responsibility**  | 
|---|---|
|  butler-context-retrieval  |  Historical context and decision retrieval  |
|  butler-session-reflection  |  Post-task reflection  |
|  butler-memory-curation  |  Candidate review and deduplication  |
|  butler-adr-lifecycle  |  Architectural decision proposals  |
|  butler-regression-learning  |  Failure-to-test conversion  |
|  butler-agent-evaluation  |  Performance benchmarking  |
|  butler-security-audit  |  Independent security analysis  |
|  butler-task-planning  |  Dependency-aware task decomposition  |
Each skill contains:

* `SKILL.md`
* Supporting scripts where required.
* Canonical resources.
* Tests for deterministic functionality.
Skills should propose improvements rather than directly change accepted institutional knowledge.

---

## **7. Rules**

Create the following governance rules:

1. `architecture.md`
2. `security.md`
3. `memory-governance.md`
4. `testing-and-evals.md`
5. `collaboration.md`

⠀
Retain the existing macOS and Chrome rules.

Core rules:

* One primary writer per module.
* Shared contracts require cross-platform review.
* All permanent decisions require human approval.
* Memory promotion requires evidence.
* Historical decisions are never silently overwritten.
* Rejected candidates remain auditable.
* Evaluation baselines cannot be changed to conceal failures.
* Sensitive customer information must never enter engineering memory.
---

## **8. Hooks**

Implement native Claude Code command hooks with shared Python adapters.

|  **Event**  |  **Function**  | 
|---|---|
|  SessionStart  |  Retrieve project context  |
|  UserPromptSubmit  |  Retrieve task-specific context  |
|  PreToolUse  |  Enforce deterministic security policies  |
|  PostToolUse  |  Capture redacted event metadata  |
|  PreCompact  |  Preserve session checkpoint  |
|  SubagentStop  |  Validate specialist completion  |
|  Stop  |  Validate completion and enqueue reflection  |
|  SessionEnd  |  Finalise session metadata  |
Use event-specific input and output schemas.

All hook processing must be idempotent where repeated invocation is possible.

Reflection must execute asynchronously through an outbox worker.

Do not store complete transcripts by default.

---

## **9. Memory domain models**

Implement:

* Experience
* ExperienceEvent
* Reflection
* KnowledgeCandidate
* KnowledgeEvidence
* KnowledgeRecord
* MemoryVersion
* MemoryRelationship
* ApprovalDecision
* RetrievalEvent
* AgentEvaluation
* SessionCheckpoint
Required canonical schemas:

```
engineering-intelligence/schemas/
├── Experience.schema.json
├── Reflection.schema.json
├── KnowledgeCandidate.schema.json
├── KnowledgeEvidence.schema.json
├── KnowledgeRecord.schema.json
├── ApprovalDecision.schema.json
├── MemoryVersion.schema.json
├── RetrievalEvent.schema.json
└── AgentEvaluation.schema.json
```

Use JSON Schema Draft 2020-12.

Reject unexpected fields. Validate timestamps, enums, references and required provenance.

---

## **10. SQLite persistence**

> **Superseded by [ADR-0011](engineering-intelligence/adr/0011-memory-domain-separation-and-a-governed-engineering-memory-h.md).** Engineering memory now lives in PostgreSQL (schema `butler_intel`); hooks write a local session journal and read a validated knowledge snapshot instead of opening a database. This section is kept as the original specification. Runbook: `docs/engineering-intelligence/operations/intelligence-postgres.md`.

Initial database:

`butler-intelligence.sqlite3`

Tables:

* sessions
* experiences
* experience_events
* reflections
* knowledge_candidates
* knowledge_evidence
* knowledge_records
* memory_versions
* memory_relationships
* approval_decisions
* retrieval_events
* evaluation_runs
* evaluation_results
* session_checkpoints
* outbox_events
* audit_events
Use:

* Foreign key enforcement.
* WAL mode.
* Short write transactions.
* Unique event identifiers.
* Application-level write coordination.
* Versioned migrations.
* Tested backup and restore.
* SQLCipher or equivalent encryption.
Use FTS5 for initial lexical retrieval.

Do not introduce vector search in v1.

The database is local. Shared institutional knowledge is a logical sharing model, not a shared writable SQLite file across developers.

Future multi-developer sharing should use authenticated knowledge synchronisation with version conflict detection and human approval.

---

## **11. Application services**

Implement:

```
ExperienceService
ReflectionService
RetrievalService
CandidateService
ApprovalService
EvaluationService
VersioningService
ProvenanceService
```
