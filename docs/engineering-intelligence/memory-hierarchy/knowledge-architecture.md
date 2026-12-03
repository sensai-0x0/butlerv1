# Knowledge architecture for Butler's coding agents

How the agents that build Butler get the right knowledge, at the right time, with the right authority. It applies the guide in [`engineering-memory.md`](engineering-memory.md) to this repository. The memory model it builds on is [`.agents/memory/butlers-memory.md`](../../../.agents/memory/butlers-memory.md).

**The core principle:** memory is not a place to store everything an agent needs. It is one of six mechanisms, each with a different job, a different loading behaviour and a different authority. Mixing them causes instruction bloat, conflicting assumptions, and agents that slowly become less reliable.

> A rule is not a memory, and a memory is not a guarantee that something will happen.

## 1. The six mechanisms in Butler

| # | Mechanism | Its job | Where it is in Butler | Loaded |
|---|---|---|---|---|
| 1 | **Root instructions** | Orientation: what Butler is, where things are, how to build and test, the boundaries | `CLAUDE.md`, `AGENTS.md`, directory `AGENTS.md` files | Every session |
| 2 | **Rules** | What an agent must or must not do | `.claude/rules/*` (always loaded), `.agents/rules/*` (per domain) | Every session, or by path |
| 3 | **Memory** | What has been learned: facts, decisions in context, pitfalls, history | Engineering memory in PostgreSQL (`butler_intel`); approved items are injected by hooks | On demand, by relevance |
| 4 | **Skills** | How a repeatable task is done | `.agents/skills/*/SKILL.md` | On invocation |
| 5 | **Specialist agents** | Who does which work, with isolated context | `.claude/agents/*.md` | When delegated to |
| 6 | **Hooks and CI** | Deterministic enforcement outside the model | `.claude/hooks/*`, `.agents/hooks/*`, `.githooks/*`, `.github/workflows/*`, the verify gate | On lifecycle events, commits, pushes and CI runs |

Butler's coding agents also have Claude Code's own per-user auto memory (`~/.claude/projects/<project>/memory/`). It is a personal working index for one assistant, not institutional knowledge: nothing critical may live only there.

### Three knowledge domains

| Domain | The question | Butler's artefacts |
|---|---|---|
| **Operational** | How do we work? | `CLAUDE.md`, rules, skills, hooks |
| **Institutional** | What does the project know? | ADRs, architecture docs, contracts and schemas, approved engineering memory |
| **Execution** | Who does the work, and what is happening now? | Specialist agents, evaluation suites, session journal and task state |

The repository's documentation and ADRs are the shared, reviewable source of institutional knowledge. Engineering memory indexes and enriches it. It never replaces it for a critical decision.

## 2. What belongs where

| You have… | It goes to | Never to |
|---|---|---|
| A mandatory instruction | `CLAUDE.md` (universal) or a rule (scoped) | memory only |
| An architecture decision | An ADR (`butler-adr-lifecycle`) | memory or a transcript only |
| A repeatable procedure | A skill | a rule |
| A learned, verified project fact or pitfall | Engineering memory (`butler-intel propose`) | `CLAUDE.md` |
| A specialist's working knowledge | That agent's `.claude/agents/*.md`, or memory scoped to that agent | the only home of a security invariant |
| Temporary progress | Task state (session journal) | permanent memory |
| A guess | A hypothesis (a candidate awaiting review) | anything presented as fact |

## 3. The authority hierarchy

When knowledge is used to decide something, its source sets how far it can be trusted. From most to least authoritative:

| Rank | Source | What it establishes |
|---|---|---|
| 1 | **Accepted ADR**, and rules derived from it | What *should* be: the authoritative decision |
| 2 | **Verified code and tests** | What currently *is*, not what should be |
| 3 | **Approved documentation** | Documented knowledge |
| 4 | **Approved engineering memory** | A learned, human-approved observation |
| 5 | **Hypothesis** (pending candidate, unverified claim) | Something to investigate, never to act on as fact |

Superseded or retired items keep their place in history but have **no** current authority.

This is a Butler governance convention, not a built-in Claude Code precedence mechanism.

## 4. When knowledge conflicts

An agent must never just use whichever statement it saw first. In order:

1. **Accepted decisions beat historical observations.** A current accepted ADR outranks any memory or older document that disagrees.
2. **Scoped rules win for their files.** A rule scoped to a path overrides a general rule for that path.
3. **Code shows what exists, not what should exist.** If code disagrees with an accepted ADR, the code is the discrepancy: report it and propose a fix or a superseding ADR; don't silently adopt the code's behaviour as the rule.
4. **Superseded knowledge is history.** Use it to explain how things got here, never as current guidance.
5. **Unresolved contradictions are investigated, not reconciled.** Surface both sides with their sources, then record a hypothesis or ask a person. Never pick one silently.

## 5. Five principles

1. **Memory is not authority.** An observation becomes a decision only through explicit review and acceptance.
2. **Rules are not security.** Anything that must never happen is enforced by permissions, hooks, tests or the database, not by an instruction.
3. **Context is scarce.** Keep root instructions concise, scope rules to paths, and load deeper knowledge progressively through skills, agents and retrieval.
4. **Knowledge has provenance.** Record where it came from, when it was verified, whether it still holds, and what superseded it.
5. **Memory is evaluated.** Retaining something must measurably improve outcomes; evaluations catch memory that misleads.

> Memory preserves what we have learned. Rules preserve how we agree to work. Skills preserve how we repeatedly execute. Evaluations preserve the evidence that the system is getting better.

## 6. Retrieval sequence for a task

1. **Identify the task:** affected modules, files, contracts and owners.
2. **Read the applicable instructions:** root files and the rules for those paths.
3. **Find the decisions:** the ADRs and architecture docs that govern the area.
4. **Retrieve history:** relevant approved memory and past failures (injected context, `butler-intel retrieve`).
5. **Verify against reality:** read the current code, tests, schemas and dependencies.
6. **Execute:** plan, delegate, implement, test.
7. **Consolidate:** record what was learned where it belongs (section 2), through the maintenance workflow, never by promoting your own observations.
