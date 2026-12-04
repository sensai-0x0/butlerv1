Butler Guided Goals
These two questions are actually closely connected. The second introduces an important architectural concept for Butler: guided, multi-stage workflows that turn a high-level goal into a sequence of coordinated activities and deliverables.

Let’s unpack both, because I think this could become a significant part of Butler’s product architecture.

### **1. What is an ADR?**

ADR stands for Architecture Decision Record.

It is a short, structured document that records an important technical decision, why it was made, what alternatives were considered and what consequences follow.

Think of it as the institutional memory of your engineering architecture.

Without ADRs, an engineering team often remembers what it built but gradually forgets why it built it that way.

### **Example from Butler**

Imagine you’re deciding how Butler should communicate between its macOS application and Chrome extension.

You have three options:

|  **Option**  |  **Advantages**  |  **Disadvantages**  | 
|---|---|---|
|  Localhost HTTP  |  Easy to implement  |  Exposes a local network service  |
|  WebSocket  |  Persistent communication  |  Additional service and security complexity  |
|  Native Messaging + IPC  |  Native integration, explicit trust boundaries  |  More implementation complexity  |
You decide to use Native Messaging and authenticated Unix socket IPC.

An ADR captures that decision.

ADR-004

Accepted

Butler uses Native Messaging and authenticated IPC

Example architecture decision

Context

Butler requires communication between its Chrome extension and native macOS host.

Decision

Use Chrome Native Messaging to communicate with the macOS host, with authenticated local IPC for internal communication.

Alternatives considered

* Localhost HTTP.
* WebSockets.
* Native Messaging.
Consequences

* No generic localhost HTTP service.
* More explicit connection lifecycle management.
* Stronger separation of browser and host responsibilities.
* Additional framing and authentication tests.
### **ADR lifecycle**

```
flowchart TD
    A[Architectural question]
    B[Investigate alternatives]
    C[Write ADR proposal]
    D[Specialist review]
    E{Human decision}
    F[Accepted]
    G[Rejected]
    H[Superseded]
    I[Implementation]
    A --> B --> C --> D --> E
    E -->|Approve| F --> I
    E -->|Reject| G
    F --> H
```

### **When should Butler use an ADR?**

Use one when a decision:

* Changes system architecture.
* Introduces a significant dependency.
* Changes security or privacy boundaries.
* Changes a shared API or contract.
* Changes data ownership or persistence.
* Establishes an important engineering convention.
* Supersedes an existing decision.
Don’t write ADRs for every small implementation choice.

The connection to your memory architecture: ADRs are a form of normative institutional memory. They record what the organisation has decided should be true, rather than simply what an agent observed.

### **2. Your proposed feature: predefined macro goals**

I think this is a very promising direction for Butler.

What you’re describing is more than a collection of templates or automated tasks.

You’re describing a Goal-Oriented Workflow Engine.

A user expresses a high-level objective, and Butler guides them through a structured sequence of work until the objective is achieved.

For example:

I want to establish a consulting business and prepare the documentation required to launch it.

Butler shouldn’t simply generate a business plan.

It should understand that the goal requires several related activities, decisions, research tasks and documents.

It should guide the user through those activities, preserve their progress and coordinate the production of the final deliverables.

### **Butler Guided Goals**

Proposed product capability

From intention to completed outcome

The user defines what they want to achieve. Butler provides the structure, identifies dependencies, coordinates work and helps complete the deliverables.

Business formation

Business plan, financial model, market research.

Project delivery

Scope, tasks, dependencies, milestones.

Learning goals

Curriculum, activities, assessments.

Business operations

Marketing, processes, operational documentation.

The key idea is that the user doesn’t need to know all the steps in advance.

Butler supplies the structure, while the user retains control over decisions.

### **2.1 The distinction: macro goal versus workflow**

I’d separate three concepts.

|  **Concept**  |  **Meaning**  |  **Example**  | 
|---|---|---|
|  Goal Blueprint  |  Reusable definition of how to achieve an objective  |  Establish a consulting business  |
|  Goal Instance  |  A particular user’s execution of that blueprint  |  Alex’s consulting business  |
|  Workflow Step  |  An individual activity within that execution  |  Research competitors  |
This distinction is important because the same blueprint might be used thousands of times, but every user will have different circumstances, information and outcomes.

I’d give the feature a working name: Butler Guided Goals.

Its central principle:

The user defines the destination. Butler understands the journey, coordinates the work and helps produce the outcomes.

### **2.2 Example: Establish a business and produce a business plan**

Let’s design the experience.

The user says:

“I want to establish a technology consultancy and prepare a comprehensive business plan.”

Butler recognises this as a macro goal and proposes a structured workflow.

Goal: Establish a technology consultancy

Illustrative workflow

9 stages · Multiple deliverables · Human decision gates

Overall progress

2 / 9 stages

* Discovery and objectives

* Complete

* Define the business, founder objectives, constraints and success criteria.

* Deliverable: Business concept brief
* Business model

* Complete

* Define services, customers, value proposition, pricing and revenue model.

* Deliverable: Business model canvas
* Market research

* Pending

* Identify competitors, demand, customer segments and market positioning.

* Deliverable: Market research report
* Service and product strategy

* Define service packages, delivery methods and differentiation.

* Deliverable: Service portfolio
* Marketing and sales strategy

* Identify acquisition channels, sales processes and positioning.

* Deliverable: Go-to-market plan
* Operations and delivery

* Establish systems, resources, suppliers and operating procedures.

* Deliverable: Operating model
* Financial planning

* Model revenue, expenses, cash flow, startup costs and scenarios.

* Deliverable: Financial model and assumptions register
* Risk and governance

* Identify operational, commercial, legal and financial risks.

* Deliverable: Risk register
* Business plan assembly and review

* Reconcile the research, strategy and financial model into a coherent plan.

* Deliverables: Executive summary, complete business plan and implementation roadmap
Notice something important: these stages are not necessarily a simple linear sequence.

Financial planning may expose a problem with the pricing model. Market research may change the service offering. The business model may need to be revised.

Butler should support iteration without losing previously completed work.

### **3. How the user experiences it**

I’d design the experience around a conversational goal initiation, followed by a structured workspace.

### **Step 1: User expresses an intention**

The user says:

“I want to start a technology consultancy.”

Butler responds with an interpretation:

* Goal: Establish a technology consultancy.
* Desired outcome: A viable business plan and launch roadmap.
* Likely deliverables: Business plan, market research, financial model, operating model.
* Potential considerations: Australian business structure, taxation, insurance and regulatory requirements.
Butler proposes a Goal Blueprint.

### **Step 2: Butler conducts discovery**

Rather than immediately generating documents, Butler asks the questions needed to establish the scope.

For example:

* What services will the consultancy offer?
* Who are the intended customers?
* Will it operate as a sole trader or company?
* What is the initial investment budget?
* Is the objective a full-time business or a side venture?
The user can answer conversationally, upload existing documents or defer unknown questions.

Important: Butler should distinguish information supplied by the user from assumptions it makes.

### **Step 3: Butler generates the workflow**

The system constructs a personalised execution plan.

The user can see:

* Stages.
* Activities.
* Dependencies.
* Expected documents.
* Decisions requiring their input.
* Progress.
* Outstanding questions.
The user approves the proposed plan before execution.

### **Step 4: Butler executes collaboratively**

Each workflow stage becomes an independently manageable unit of work.

For example, market research might involve:

* Researching industry conditions.
* Identifying competitors.
* Examining pricing.
* Identifying market gaps.
* Preparing a report.
Butler can use specialist agents to undertake the work, but the user sees the outputs and can correct assumptions.

### **Step 5: Butler assembles the deliverables**

The outputs are maintained as connected documents, not disconnected AI-generated files.

For example:

Business plan document collection

01

Business concept brief

Approved

02

Market research report

Draft

03

Business model canvas

Approved

04

Service portfolio

Pending

05

Marketing strategy

Pending

06

Financial model

Pending

07

Risk register

Pending

08

Master business plan

Pending

When an upstream document changes, Butler identifies downstream documents that may need revision.

That’s a particularly valuable capability.

### **4. The underlying architecture**

I would build this as a distinct capability within Butler, not as a single enormous agent or a collection of skills.

The working architectural name is Goal Orchestration Engine.

### **Goal Orchestration Engine**

User Intent

Natural language · Existing files · Desired outcomes

Goal Interpreter

Classifies intent and selects a Goal Blueprint

Goal Planner

Personalises stages, dependencies and acceptance criteria

Workflow Execution Engine

Task manager

Dependencies and state

Agent router

Specialist execution

Artifact manager

Documents and files

Approval manager

Human decisions

Goal Memory and Evaluation

History · Progress · Feedback · Revisions · Outcomes

### **4.1 The most important distinction: Blueprint versus execution**

A Goal Blueprint is a reusable definition.

A Goal Instance is a user’s actual execution.

For example:

```
Blueprint
  establish-business-v1
       |
       +---- User A: Consulting business
       |
       +---- User B: Online retail business
       |
       +---- User C: Hospitality business
```

All three use the same underlying framework, but Butler creates different task graphs and deliverables.

The blueprint should define:

* Goal description.
* Intended outcomes.
* Prerequisites.
* Stages.
* Tasks.
* Dependencies.
* Required inputs.
* Optional inputs.
* Decision gates.
* Deliverable specifications.
* Completion criteria.
* Relevant agent capabilities.
The instance stores:

* User-specific information.
* Approved assumptions.
* Actual task state.
* Generated documents.
* Decisions.
* Progress.
* Feedback.
* Deviations from the original blueprint.
This is essential for reusability.

### **4.2 Use a DAG for workflow dependencies**

I would represent execution as a directed acyclic graph (DAG), with explicit conditional branches and controlled revision cycles.

For the business plan:

```
flowchart TD
    A[Business Discovery]
    B[Business Model]
    C[Market Research]
    D[Service Strategy]
    E[Marketing Strategy]
    F[Operations]
    G[Financial Model]
    H[Risk Assessment]
    I[Business Plan Assembly]
    J[Human Review]
    K[Final Deliverables]

    A --> B
    B --> C
    C --> D
    C --> E
    D --> E
    D --> F
    E --> G
    F --> G
    G --> H
    H --> I
    E --> I
    F --> I
    I --> J
    J -->|Approved| K
    J -->|Changes required| D
```

The graph allows independent tasks to execute in parallel while protecting dependencies.

For example, market research and operational planning might begin independently once the initial business concept is approved.

Financial modelling should wait until its key assumptions are sufficiently defined.

The engine must detect when a change to an upstream input invalidates an existing downstream deliverable.

### **5. Goal Blueprint schema**

I’d make Goal Blueprints declarative YAML documents initially.

This makes them:

* Versionable in Git.
* Human-readable.
* Easy to validate.
* Portable across agent implementations.
* Easy to review and improve.
Example:

```
id: establish-business
version: 1.0.0
name: Establish a Business
category: business
description: >
  Guide a user from a business concept to a
  reviewed business plan and launch roadmap.

outcomes:
  - business_concept
  - validated_business_model
  - market_research
  - financial_model
  - business_plan
  - launch_roadmap

discovery:
  required:
    - business_idea
    - operating_region
  optional:
    - budget
    - customer_segments
    - founder_experience
    - target_launch_date

stages:
  - id: discovery
    name: Business Discovery
    tasks:
      - id: define_objectives
        capability: business_analysis
        required: true

      - id: identify_constraints
        capability: business_analysis
        required: true

    outputs:
      - business_concept_brief

  - id: business_model
    name: Business Model
    depends_on:
      - discovery

    tasks:
      - id: define_value_proposition
        capability: business_strategy

      - id: define_revenue_model
        capability: business_strategy

    outputs:
      - business_model_canvas

  - id: market_research
    name: Market Research
    depends_on:
      - business_model

    tasks:
      - id: research_market
        capability: market_research

      - id: research_competitors
        capability: market_research

    outputs:
      - market_research_report

  - id: financial_planning
    name: Financial Planning
    depends_on:
      - business_model
      - market_research

    tasks:
      - id: develop_financial_model
        capability: financial_analysis

    outputs:
      - financial_model
      - assumptions_register

  - id: final_plan
    name: Assemble Business Plan
    depends_on:
      - market_research
      - financial_planning

    tasks:
      - id: assemble_business_plan
        capability: document_assembly

    approval_required: true

    outputs:
      - master_business_plan

governance:
  user_approval_required:
    - business_assumptions
    - financial_assumptions
    - final_plan

  allow_stage_revisions: true
  preserve_document_versions: true
```

This is a conceptual schema, not yet a validated implementation.

I’d add JSON Schema validation and Pydantic models before allowing execution.

One important design improvement: distinguish `capability` from `agent`.

A blueprint should request a capability such as `financial_analysis`, not permanently depend on a specific agent named `financial-engineer`.

The orchestrator can then route the capability to whichever approved agent is available.

That makes blueprints reusable even as your agent network evolves.

### **6. How the agents should support Guided Goals**

I’d introduce a second, smaller agent network dedicated to goal execution.

These are not replacements for your engineering agents. They are runtime agents that Butler uses to help customers achieve their goals.

|  **Agent**  |  **Responsibility**  | 
|---|---|
|  Goal interpreter  |  Understand the desired outcome  |
|  Goal architect  |  Construct the workflow  |
|  Research agent  |  Gather and validate information  |
|  Strategy agent  |  Evaluate options and recommendations  |
|  Specialist agents  |  Perform domain-specific work  |
|  Document agent  |  Generate and reconcile deliverables  |
|  Quality reviewer  |  Validate completeness and consistency  |
|  Progress coordinator  |  Track dependencies and user decisions  |
For the business-plan example:

* Research agent investigates the market.
* Strategy agent evaluates positioning.
* Financial specialist develops scenarios.
* Document agent assembles the business plan.
* Quality reviewer checks inconsistencies.
* Progress coordinator presents outstanding decisions.
I would not run all agents for every task. The orchestrator should invoke capabilities on demand.

### **An important architectural distinction**

Your engineering intelligence agents improve the way Butler is developed.

Your Guided Goals agents help customers accomplish things.

The two systems can share agent orchestration infrastructure, evaluation tooling and some general engineering practices, but their memories, permissions, data and identities must remain isolated.

### **7. The connection to Butler’s memory architecture**

This is where I think your original Engineering Intelligence Foundation becomes particularly useful.

Guided Goals create a second kind of memory: goal and workflow memory.

Imagine a user completes a business plan.

Butler should retain:

* The original objective.
* The decisions made.
* The user’s approved assumptions.
* The documents created.
* The dependencies between documents.
* Which recommendations were accepted or rejected.
* Which stages required substantial revision.
* The final outcome.
On a future goal, Butler can use this history appropriately.

For example:

A user later says:

“I’d like to expand the consultancy into New Zealand.”

Butler already understands the existing business model, services, operational structure and financial assumptions.

It can propose an expansion workflow rather than asking the user to recreate everything.

### **7.1 Two memory domains, one orchestration platform**

### **Butler Memory Architecture**

Engineering Intelligence

Used by Butler development agents

* Engineering experiences.
* Architectural decisions.
* Technical discoveries.
* Agent performance.
* Approved engineering knowledge.
Shared orchestration infrastructure, separate access controls

User Goal Intelligence

Used by Butler product agents

* User goals.
* Workflow instances.
* User-approved decisions.
* Documents and artifacts.
* Personal preferences.
* Completed outcomes.
For the product, I’d introduce four additional entities:

|  **Entity**  |  **Purpose**  | 
|---|---|
|  GoalProfile  |  The user’s desired outcome  |
|  GoalInstance  |  The active execution  |
|  WorkflowEpisode  |  A historical execution experience  |
|  GoalLearning  |  A reusable improvement to a blueprint  |
A `GoalLearning` might record that a particular stage consistently needs more information before financial modelling can begin.

But it must not silently change the canonical blueprint.

Instead, Butler can propose a blueprint improvement, evaluate it and publish a new version after appropriate approval.

This gives you a second self-improvement loop, separate from engineering intelligence.

### **8. Document intelligence: the feature that makes this genuinely powerful**

I would go a step further than generating individual documents.

Build a Document Relationship Engine.

A business plan isn’t eight unrelated documents. It’s a connected body of knowledge.

For example:

```
flowchart TD
    A[Business Concept]
    B[Business Model]
    C[Market Research]
    D[Service Portfolio]
    E[Marketing Strategy]
    F[Operating Model]
    G[Financial Model]
    H[Risk Register]
    I[Master Business Plan]
    J[Launch Roadmap]

    A --> B
    B --> C
    C --> D
    C --> E
    D --> F
    D --> G
    E --> G
    F --> G
    G --> H
    B --> I
    C --> I
    D --> I
    E --> I
    F --> I
    G --> I
    H --> I
    I --> J
```

Each document should have:

* Its own version.
* Its source inputs.
* Its generation history.
* Its approval state.
* Its dependencies.
* Its validation results.
Suppose the user changes their pricing from $150 to $200 per hour.

Butler should identify that the change may affect:

* Service portfolio.
* Revenue projections.
* Cash-flow forecast.
* Financial assumptions.
* Master business plan.
It should flag those relationships and offer to update the affected deliverables.

This is a much more valuable experience than simply asking an LLM to regenerate a business plan.

### **Suggested document schema**

```
artifact_id: ART-00021
goal_instance_id: GOAL-00001

name: Financial Model
type: spreadsheet
version: 2

status: awaiting_review

dependencies:
  - ART-00004
  - ART-00012

source_inputs:
  - business_model
  - pricing_assumptions
  - market_research

generated_by:
  capability: financial_analysis

validation:
  status: passed
  checks:
    - formulas_valid
    - assumptions_documented
    - scenarios_present

approval:
  required: true
  status: pending
```

The document engine should preserve the distinction between sourced facts, user-provided assumptions, model-generated estimates and professional recommendations.

For Australian business planning, the blueprint can include links to relevant government resources such as business.gov.au and the Australian Taxation Office. Financial, tax and legal decisions should be appropriately flagged for qualified professional review.

### **9. What I would build first: the MVP**

There is a temptation to create an enormous catalogue of predefined goals.

I wouldn’t.

I’d build a generic engine and prove it with three blueprints.

### **Guided Goals MVP**

1. Business Plan

Primary blueprint

Discovery, research, strategy, financial planning and document assembly.

2. Project Launch

Scope, requirements, tasks, milestones, risks and delivery documentation.

3. Learning Programme

Assess starting knowledge, develop curriculum, schedule activities and measure progress.

These three test substantially different workflow patterns:

* Document-heavy.
* Task and dependency-heavy.
* Adaptive and learning-oriented.
If the same engine supports all three, you have a genuinely reusable product capability.

### **9.1 Proposed implementation phases**

|  **Phase**  |  **Deliverable**  | 
|---|---|
|  G1  |  Goal Blueprint schema and registry  |
|  G2  |  Goal interpreter and discovery  |
|  G3  |  DAG workflow planner and state machine  |
|  G4  |  Task orchestration and agent routing  |
|  G5  |  Artifact generation and versioning  |
|  G6  |  User approvals and progress interface  |
|  G7  |  Goal memory and historical learning  |
|  G8  |  First three blueprints and evaluation  |
I’d put the workflow state machine in deterministic application code, with the LLM responsible for interpreting intent, generating plans and performing specialist work.

That is important: the LLM should not be the sole authority on whether a task is complete or whether its dependencies have been satisfied.

### **10. How this changes the Butler repository architecture**

I’d add a new product capability rather than mixing Guided Goals into `engineering-intelligence/`.

```
core/
├── macos/
├── chrome/
└── goals/
    ├── domain/
    │   ├── goal.py
    │   ├── blueprint.py
    │   ├── workflow.py
    │   ├── task.py
    │   ├── artifact.py
    │   └── approval.py
    │
    ├── application/
    │   ├── interpret_goal.py
    │   ├── create_goal.py
    │   ├── plan_workflow.py
    │   ├── execute_task.py
    │   ├── update_progress.py
    │   └── evaluate_goal.py
    │
    ├── orchestration/
    │   ├── dag_scheduler.py
    │   ├── agent_router.py
    │   ├── dependency_resolver.py
    │   └── state_machine.py
    │
    ├── artifacts/
    │   ├── generator.py
    │   ├── versioning.py
    │   ├── dependencies.py
    │   └── validation.py
    │
    ├── memory/
    │   ├── goal_history.py
    │   ├── workflow_episodes.py
    │   └── goal_learning.py
    │
    └── blueprints/
        ├── business/
        │   └── establish-business/
        ├── projects/
        │   └── project-launch/
        └── learning/
            └── learning-programme/
```

This is a proposed logical module layout, not a recommendation to force all of Butler’s product logic into Python. The execution engine should respect the existing Swift/macOS ownership boundaries and shared contracts. Python can initially support the agent and blueprint authoring layer.

### **11. My strongest architectural recommendation**

I see three interconnected capabilities emerging in Butler:

### **1. Goals**

Intent

Understand what the user wants to accomplish.

What are we trying to achieve?

### **2. Workflows**

Execution

Coordinate the activities, agents, dependencies and deliverables.

What needs to happen, and in what order?

### **3. Memory**

Continuity

Preserve decisions, progress, outcomes and lessons.

What have we learned that should influence what happens next?

These are the foundations of a product that can help somebody accomplish a complicated objective without requiring them to become an expert in project management, document production or agent orchestration.

I would treat Guided Goals as a major Butler product capability, with its own architecture, blueprint registry and workflow engine. It should be built on top of your existing agent and memory infrastructure, rather than implemented as a giant skill.

The particularly exciting part is that the system can eventually learn which sequences work best for different types of goals, while keeping the user in control of the decisions and outcomes.

That gives Butler a progression from answering questions, to helping with individual tasks, to guiding someone through an entire undertaking.
