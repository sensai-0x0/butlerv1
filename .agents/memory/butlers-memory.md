# Butler's memory

What Butler remembers, how that knowledge is classified, how it matures from passing experience into durable knowledge, and who may change it. This is the conceptual model every memory store in Butler follows. It states **what** must be true, not **how** each store implements it.

Read this before designing, changing or reading any memory: engineering memory (`engineering-intelligence/`), product memory (Butler.app), or Supervisor memory (`core/intelligence/supervisor/`).

---

## 1. The foundation: six kinds of knowledge

Think of Butler as an organisation that learns from its work. It keeps meeting notes, established facts, operating procedures, rules and policies, ideas still under investigation, and a record of what is being worked on right now. All of these are memory, but they are not treated equally.

Butler distinguishes **six memory types**. They are six kinds of knowledge with different purposes, lifetimes and levels of trust. They are **not** six tables, six databases, or a ranking of importance.

| # | Type | The question it answers | In short |
|---|---|---|---|
| 1 | **Episodic** | What happened? | Specific experiences, events, conversations, decisions and outcomes |
| 2 | **Semantic** | What do we know? | Facts, concepts and verified knowledge learned from experience or trusted sources |
| 3 | **Procedural** | How do we do it? | Repeatable methods, workflows, practices and skills |
| 4 | **Normative** | What must we follow? | Accepted constraints, architecture decisions, standards and governance requirements |
| 5 | **Hypothesis** | What might be true? | Unverified explanations, ideas, suspected problems and proposed improvements |
| 6 | **Task state** | What is happening now? | Temporary working context: active tasks, progress, blockers, unfinished decisions |

This distinction is a foundational architecture decision. Preserve it in every store.

### Memory hierarchy is not Supervisor authority

Two different things are easy to conflate:

- **The memory hierarchy** is what Butler remembers, how knowledge is classified, and how it progresses from temporary experience to durable knowledge.
- **Supervisor authority** is how Butler evaluates its own performance and **proposes** changes to its memory, agents, skills, workflows and architecture.

The Supervisor governs the *improvement* of the memory system. It does not own all memory, and it never has unrestricted authority to rewrite it.

---

## 2. The six types in detail

### Type 1. Episodic memory: what happened?

A record of individual experiences. Example: an engineer asks Butler to investigate a failing integration; Butler delegates to an agent, finds a configuration issue, makes a change and runs tests. That whole experience is one **episode**. It may hold the request, the agents involved, actions taken, tools used, evidence found, decisions made, what succeeded or failed, what the user corrected, and the outcome.

**An episode is not automatically a fact.** "The integration failed because the token had expired" is an observation or conclusion from one experience. It may be right, but Butler keeps the evidence and confidence instead of treating it as universal truth.

Episodic memory is the **evidence base** from which other knowledge develops.

Must provide:
- persistent records of significant experiences;
- unique episode and workflow identifiers;
- links to agents, tasks, tools, evidence and outcomes;
- provenance and timestamps;
- a clear distinction between observation, interpretation and conclusion;
- retention and privacy policies;
- retrieval of the original experience;
- detection of repeated experiences and patterns.

### Type 2. Semantic memory: what do we know?

Butler's accumulated understanding of its world and operating environment: knowledge established **beyond one isolated experience**. If the integration problem recurs and Butler establishes that the service needs a particular authentication configuration, that becomes semantic memory.

Examples:
- the macOS host talks to the Python runtime through a defined IPC contract;
- the project validates data contracts with Pydantic;
- a component has a documented responsibility;
- an architectural dependency has been verified.

**An episode says something happened. Semantic memory says something is known.** Semantic knowledge carries supporting evidence and a confidence level, and it can become outdated or be superseded.

Must provide:
- durable, searchable knowledge records;
- provenance to the original evidence;
- confidence and verification status;
- relationships between concepts and entities;
- duplicate and contradiction detection;
- versioning and supersession;
- expiry or review dates for time-sensitive knowledge;
- retrieval by relevance and permission;
- verified facts kept separate from unverified interpretations.

Semantic memory is Butler's reusable knowledge base.

### Type 3. Procedural memory: how do we do it?

Repeatable ways of accomplishing work: where knowledge becomes **capability**.

- Semantic: "Butler's Swift components use Swift Package Manager."
- Procedural: "When modifying a Swift package, run the relevant tests, validate the package, inspect the build output and verify the integration contract."

Examples: performing a release, investigating a failed workflow, onboarding an agent, a security review, verifying a migration, handling a user correction, preparing a deployment.

A procedure is related to a skill but is not the same: a **procedure** describes a repeatable method; a **skill** is an operational artefact an agent uses to do the work.

Must provide:
- versioned procedures and workflow definitions;
- preconditions and expected outcomes;
- required capabilities and dependencies;
- links to the semantic knowledge they rely on;
- validation criteria and failure conditions;
- evidence of successful and unsuccessful runs;
- ownership and approval status;
- change history and retirement;
- relationships between procedures and agent skills.

**A procedure does not become authoritative because an agent used it successfully once.**

### Type 4. Normative memory: what must we follow?

Accepted constraints and decisions that govern how Butler operates.

- Semantic: Butler uses a Swift host and a Python runtime.
- Procedural: how to build and verify the Swift host.
- Normative: the Python runtime must not have unrestricted authority over macOS.

Examples: approved architecture decisions, security requirements, data classification, privacy and retention requirements, agent permissions, coding standards, governance constraints, human-approval requirements, and which technologies are permitted.

**Normative memory is knowledge about a rule, not the enforcement of it.** A record describing an approved security rule does not enforce that rule; the enforcement mechanism (a guard, a schema, a permission check) must apply it independently.

Likewise, `AGENTS.md`, `CLAUDE.md`, root rules, skills and Supervisor instruction files are **operational instruction artefacts**. They are not ordinary memories, and agents may not freely rewrite them.

Must provide:
- a governed register of accepted decisions and constraints;
- explicit approval and ownership;
- versioning and decision history;
- evidence and rationale;
- effective dates and review requirements;
- supersession and retirement;
- traceability to affected components and policies;
- descriptive knowledge kept separate from enforceable policy;
- protection against unauthorised modification.

Normative memory sets the boundaries within which Butler learns and operates.

### Type 5. Hypothesis memory: what might be true?

Ideas not yet established as facts. This is essential for a Supervisor that is expected to improve the system. If three agents keep making the same mistake in one workflow, the Supervisor might propose: "the agent instructions may be ambiguous." That is a **hypothesis**, not a verified diagnosis.

Other examples:
- a retrieval problem may be caused by poor metadata;
- two agents may have overlapping responsibilities;
- a skill may be outdated;
- a workflow may need another validation step;
- a new procedure may improve completion rates.

**Hypotheses stay visibly provisional until investigated.**

Must provide:
- persistent records of hypotheses and suspected problems;
- evidence for **and against** each one;
- confidence and uncertainty;
- links to the affected memories, agents, skills and workflows;
- a proposed way to verify it;
- experiment and evaluation results;
- status and lifecycle tracking;
- promotion into another type when justified;
- rejection and retirement, with reasons.

This is where the Supervisor's analytical work begins. It must never confuse a plausible explanation with an established fact.

### Type 6. Task-state memory: what is happening now?

Butler's working context. If Butler is halfway through a large change, with three agents assigned (one finished, one blocked, one still investigating), the status of that work is task state.

Examples: the current request, the active workflow, the current plan, agent assignments, completed and pending tasks, blockers, temporary decisions, intermediate results, checkpoints and recovery information.

The most temporary type. It must be possible to resume an interrupted task **without pretending every intermediate thought is permanent knowledge**.

Must provide:
- persistent active workflow state;
- task and subtask relationships;
- agent ownership and execution status;
- checkpoints and recovery information;
- dependencies and blockers;
- temporary context and intermediate results;
- expiry and cleanup policies;
- links to the episodic records a task produces;
- explicit handling of abandoned and interrupted work.

**Task state never silently becomes permanent knowledge.**

---

## 3. How the six types work together

The types are connected, but they are **not a compulsory linear progression**. A task might create an episode, produce a hypothesis, be checked against evidence, yield a new semantic fact and eventually an approved procedure. An unrelated architecture decision may go straight to normative memory.

An illustrative learning path (not every incident produces all six):

1. **Task state:** an agent is investigating a failed integration.
2. **Episodic:** the incident, actions, logs, evidence and outcome are recorded.
3. **Hypothesis:** Butler suspects a token-refresh failure caused it.
4. **Semantic:** evidence establishes the relevant authentication behaviour.
5. **Procedural:** an approved diagnostic procedure is created or updated.
6. **Normative:** if the incident reveals a security requirement, an authorised decision establishes the new constraint.

The **Supervisor evaluates this process**. It asks:
- Was the experience recorded accurately?
- Was the right evidence retained?
- Was the hypothesis reasonable?
- Was the resulting knowledge verified?
- Is an existing procedure sufficient?
- Does the change need an architecture decision?
- Did the change improve performance without regressions?

---

## 4. Five independent dimensions

The six types describe the **meaning and governance** of information. They do not dictate storage. Every memory record is described on five separate dimensions, and keeping them apart is what prevents a tangled memory system:

| Dimension | The question | Examples |
|---|---|---|
| **Memory type** | What kind of knowledge is this? | episodic, semantic, procedural, normative, hypothesis, task state |
| **Storage tier** | Where and how is it stored? | in-session journal, relational store, search index, encrypted on-device store |
| **Lifecycle** | How long does it stay relevant? | expires after 30 days, kept until superseded, reviewed yearly |
| **Authority** | How far can it be trusted? | provisional, verified, approved |
| **Scope** | Whom does it belong to? | a user, a project, an organisation, an environment, one session |

All six types may live in one relational database with different record types and relationships. Search indexes or specialised storage are added only when a measured requirement justifies them. Earlier Butler designs explored fast working context, semantic retrieval and durable structured storage; those are **storage and retrieval concerns, not replacements for the six types**.

---

## 5. Memory domains and governance

> The source specification ends at the start of this section ("Butler has two fundamentally different memory domains."). The text below is derived from decisions already accepted: ADR-0011 (memory domain separation), ADR-0006 (Butler.app owns product memory and consent), and the Supervisor ADRs (ADR-0020 to ADR-0023). Replace it if the original continues differently.

Butler has two fundamentally different memory domains, plus the Supervisor's own working memory. They have different owners, consent rules and retention, and **no storage, credentials or code paths are shared between them**.

| Domain | Whose knowledge | Owner and authority | Where it lives |
|---|---|---|---|
| **Product memory** | What Butler learns about and for **the person using it** | The person. Butler.app holds consent; learning is opt-in and forgotten on request. | Butler.app's encrypted on-device store |
| **Engineering memory** | What the **agents that build Butler** learn about the codebase and how to work on it | The engineering team. Agents propose; only a named person approves. | PostgreSQL, schema `butler_intel` (`engineering-intelligence/`) |
| **Supervisor memory** | The Supervisor's own continuity: prior findings, failures, experiments | The Supervisor appends; Swift and the person approve any change it proposes to Butler. | `supervisor.sqlite` (`core/intelligence/supervisor/`) |

Rules that hold across all three:
1. **The six types apply in every domain.** Each domain classifies its records by type and keeps type separate from storage tier, lifecycle, authority and scope.
2. **No cross-domain reading.** The Supervisor never reads product memory, and neither product code nor the Supervisor touches engineering memory. Customer or user data never enters engineering memory.
3. **Promotion needs authority.** Moving knowledge to a more trusted state (hypothesis to semantic, a draft procedure to approved, a proposal to normative) requires the authority that domain defines: a named person, or a deterministic check or evaluation. Model output alone never verifies anything.
4. **History is kept.** Knowledge is superseded or retired, never silently overwritten or deleted, except where a privacy rule requires deletion (for example, the person turning learning off).
5. **Instruction artefacts are not memory.** `AGENTS.md`, `CLAUDE.md`, rules, skills and Supervisor charters change only by human-reviewed commits.

---

## 6. Where each type lives today

| Type | Engineering memory (`butler_intel`) | Supervisor memory (`supervisor_memory`) | Product memory (Butler.app) |
|---|---|---|---|
| Episodic | `episodes`, `reflections`, `phase_reviews`; OCEL 2.0 export | `memory_type = episodic` | episodic tier |
| Semantic | `semantic_facts` (kinds `pitfall`, `regression`) | `memory_type = semantic` | semantic tier |
| Procedural | `procedures` (kinds `pattern`, `runbook`); skills in `.agents/skills/` | `memory_type = procedural` | procedural tier |
| Normative | `norms` (kinds `rule`, `decision`); `normative_sources`, a read-only mirror of ADRs and rules | `memory_type = normative` | — (consent and policy live in Butler.app settings, not memory) |
| Hypothesis | `hypotheses` + `hypothesis_notes` (open → investigating → supported/refuted → approved/rejected) | `memory_type = hypothesis` | — (lessons await the person's approval) |
| Task state | `tasks`, plus the session journal and decisions | `memory_type = task_state` | working tier |

In engineering memory every record also has a UUID row in `memory_records` (type, scope, authority, lifecycle), and `memory_links` relates records with typed relations. Specialist agents can own non-normative memory (`agent`). See ADR-0026.

Known gaps against this specification, to address per domain:
- **Engineering memory** covers all six types since the Engineering Memory phases (ADR-0026): typed tables, first-class links (including evidence against), a full hypothesis lifecycle with verification methods, and a task model with owners, subtasks and blockers. ADR-0026 still awaits a person's acceptance.
- **Supervisor memory** has all six types, epistemic status and supersession. Since ADR-0027 it also has:
  - a lifecycle on every revision;
  - typed links;
  - three loops (fast, session, phase) that run on each prune when due;
  - approval-only promotion, rejection and retirement.
  See `docs/supervisor/MEMORY-LOOPS.md`.
- **Product memory** has four tiers. Normative and hypothesis memory for the person are handled by settings and person-approved lessons rather than as memory types.

---

## 7. Rules for agents

- Classify before you store: say which **type** a piece of knowledge is, separately from where it is stored, how long it lives, how trusted it is, and whose it is.
- Keep the domains apart. Never copy product or user data into engineering or Supervisor memory.
- Record what happened as **episodic**; record a guess as a **hypothesis**. Never present a hypothesis or a single episode as established fact.
- Propose; don't promote. Moving knowledge to a more trusted type or authority needs the domain's approver.
- Never edit instruction artefacts (`AGENTS.md`, `CLAUDE.md`, rules, skills, charters) as if they were memory.
- Don't let task state become permanent knowledge by accident: when work ends, record the episode, and let the task state expire.
