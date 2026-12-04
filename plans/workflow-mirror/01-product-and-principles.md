---
title: "01. Product Brief, Target Scenario, Principles & PoC Definition of Done"
source: "../raw-project.md (§§ 1, 2, 3, 16), ../AGENT-PROMPT.md"
---

# Product Brief, Target Scenario & Principles

## 1. Product Brief

Build a **macOS-first AI workflow toolkit** (**Workflow Mirror**) that helps a user complete recurring knowledge-work tasks across an LLM, notes, and a Notion-style database.

- **Not a general autonomous agent:** Its first job is to recognize a user's existing workflow, propose an explicit plan, execute approved steps across connected tools, and improve from user corrections.
- **Core value proposition ("Grammarly for workflows"):** A system that understands the sequence in which a user uses tools, learns common workflows, and works alongside the user to complete them.

### Core Loop (`AGENT-PROMPT.md`)
```text
Observe
-> Infer workflow sequence
-> Propose visible plan
-> Assemble grounded context
-> Draft artifacts
-> Map to database schema
-> Request approval
-> Execute approved actions
-> Capture user corrections
-> Improve future workflow runs
```

### Primary Magic Moment
A user selects or pastes a meeting note. The system recognizes the likely task, proposes a visible workflow plan, prepares drafts and database updates, and asks for approval before committing consequential changes.

- **Example Input:** `"Turn this client call into a proposal, add decisions to the project database, and schedule a follow-up."`
- **Expected System Behavior:**
  1. Extract decisions, owners, deadlines, risks, and action items.
  2. Draft a proposal using the user's preferred structure.
  3. Map relevant facts to a `Projects` database.
  4. Show a field-level preview of the proposed database write.
  5. Request approval before writing.
  6. Create follow-up tasks after approval.
  7. Save the sequence as a reusable workflow if the user accepts it.

### Canonical PoC Vertical Fixture (`AGENT-PROMPT.md`)
- **Example Input:**
  ```text
  Client call — December 1

  We agreed to use a phased rollout for onboarding.
  Ana owns the rollout plan.
  The vendor API access is still pending.
  Next milestone is December 15.
  We need to update the project tracker and schedule a follow-up.
  ```
- **Expected Outcome:**
  ```text
  Project: Q3 customer onboarding
  Status: In progress
  Owner: Ana
  Due: December 15
  Decisions: Use phased rollout
  Risks: Vendor API access pending
  Action items:
  - Prepare phased rollout plan
  - Follow up on vendor API access
  - Schedule follow-up meeting
  ```

### Non-Goals for v1
Do **not** build:
- Fully autonomous multi-app execution.
- Broad screen monitoring, microphone monitoring, clipboard monitoring, or passive browser surveillance.
- Generic DOM automation across arbitrary websites.
- Email sending, message posting, payments, record deletion, permission modifications, or other irreversible external actions.
- Team collaboration, sharing, or enterprise administration.
- A chat-only interface.

---

## 2. Target User & Initial Vertical Scenario

- **Target User:** A knowledge worker who regularly performs structured workflows across:
  - LLM chat or drafting tools
  - Notes applications
  - Notion-style databases
  - Browser-based research or work tools
- **Initial Workflow:** `"Meeting note to project update"`
  - Capture meeting notes -> extract decisions and action items -> draft a project update -> update a project record -> create follow-up tasks -> preserve traceability to the source note.
- **Success Definition:** Go from a raw meeting note to an approved project update and database record in **under three minutes**, with **no copy-pasting between tools** and **no unapproved external writes**.

---

## 3. Product Principles

1. **Observe before automating.**
2. **Make the workflow visible and editable.**
3. **Ground every generated claim in a source.**
4. **Treat LLM output as a proposal, not an executable instruction.**
5. **Require approval for writes, external actions, and irreversible actions.**
6. **Keep sensitive workflow memory local by default.**
7. **Use the narrowest effective context.**
8. **Earn autonomy through repeated user acceptance.**
9. **Make every action auditable and reversible where possible.**
10. **Prefer typed native APIs over UI automation.**

---

## 4. Definition of Done for PoC

The proof of concept is complete when:
- [ ] A user can start from a meeting note in Notes, Chrome, or a supported web app.
- [ ] The system infers or offers the `"Meeting note to project update"` workflow.
- [ ] The system produces a visible, editable plan.
- [ ] It extracts grounded facts from the source note.
- [ ] It drafts a project update.
- [ ] It maps fields to a real Notion-style database schema.
- [ ] It shows a field-level preview before any write.
- [ ] It requires approval before committing the write.
- [ ] It creates follow-up tasks after approval.
- [ ] It saves the workflow for reuse after user confirmation.
- [ ] It learns from user corrections and improves the next run.
- [ ] It produces a complete audit trail.
- [ ] It records zero unapproved high-risk writes.
