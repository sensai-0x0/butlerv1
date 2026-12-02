---
title: "Butler Go-to-Market, Community & Open-Source Strategy"
status: "Proposed — pre-product-market-fit"
date: "2026-12-02"
audience: "Founders, product, growth, developer relations, and design partners"
planning_horizon: "90 days, followed by evidence-gated scale"
---

# Butler Go-to-Market, Community & Open-Source Strategy

> **Strategy in one sentence:** Own the *verifiable handoff*—Butler prepares the next step in the tools people already use, shows exactly why it belongs there, and waits for the person to decide.
>
> **Growth in one sentence:** Build in public for developers, recruit executive assistants through trusted practitioners, and scale only the channels that produce retained, successful handoffs—not downloads, impressions, or AI curiosity.

## 1. Executive decisions

| Decision | Recommendation | Why |
|---|---|---|
| Category | **Local-first workflow companion for verifiable handoffs.** Avoid leading with “AI assistant,” “autonomous agent,” or “Grammarly for workflows.” | The broad proactive-assistant position is already occupied. Butler needs a narrower promise that its interaction and safety model can prove. |
| Initial market | Run **two separate motions**: a public developer preview and a small, high-touch EA design-partner cohort. Allocate roughly **60% of growth effort to developers and 40% to EA partnerships** in the first 90 days. | Developers can create open-source distribution and rapid product feedback; EAs can validate recurring business value and willingness to pay. One blended campaign would serve neither well. |
| Developer wedge | **“Save the file. See the test you were about to find.”** Prove the deterministic related-test handoff before marketing learned routines or cross-tool execution. | It is concrete, demonstrable in seconds, and testable against `Cmd+P` and native editor behaviour. |
| EA wedge | **“From meeting notes to an approved project update, without re-keying the follow-up.”** Target mixed-tool, privacy-conscious Mac + Chrome workflows—not every EA. | Summarisation alone is commoditised. The value is carrying grounded facts into a destination with a reviewable diff and explicit approval. |
| Primary lead generation | Founder-led **workflow teardowns and design-partner recruitment**, amplified by practitioner partnerships and open-source contribution. Do not begin with broad paid acquisition. | Direct observation reveals whether Butler beats the status quo; trusted partners provide higher-intent reach than generic AI advertising. |
| Community | Use **GitHub as the developer home**, one optional real-time chat only when activity justifies it, and a separate facilitated EA cohort. | Two audiences need different norms. Creating several empty community destinations would fragment a small early user base. |
| Open source | **Yes, after brand, licence, and security checks.** Use Apache-2.0 for the local product, clients, contracts, and evaluation harness; keep any future managed team/admin services separate. | Open source strengthens inspectability and developer distribution. Code secrecy is a weak moat when the visible interaction can already be copied. |
| Brand | Treat **Butler as a working name until legal and discoverability clearance**. Do not spend on a large launch under the unqualified name yet. | Existing products already use “Butler” for AI assistance, including a local agent that asks before acting. Confusion would weaken search, word of mouth, and an open-source launch. |
| Scaling rule | **No broad launch until both segment-specific activation and safety gates pass.** No paid scale until retained usage and a repeatable acquisition path exist. | Speed to learning matters more than speed to a large, disappointed audience. |

### The 90-day ambition

The aim is not merely to “launch.” It is to establish:

1. one developer handoff people miss when Butler is off;
2. one EA workflow people reuse every week and are willing to pay to keep;
3. an open, inspectable project with external contributions rather than only stars;
4. two repeatable lead sources per segment; and
5. a public body of evidence—benchmarks, failure reports, and case studies—that larger competitors cannot copy merely by copying the UI.

Suggested **planning targets, not forecasts**: 100 activated developers, at least 40 still active in week four, 12 EA teams completing a pilot, six EA teams converting to paid or signing a clear paid-pilot commitment, and 20 meaningful external open-source participants (reviewers, testers, authors, or contributors). Do not trade retention or safety for these numbers.

---

## 2. Start with the hard truths

### 2.1 Product claims must match product reality

The repository describes an early-stage product. The related-test interaction is the developer prototype; the end-to-end meeting-note vertical, external writes, workflow recognition, and production distribution remain roadmap items in the [roadmap](../plans/ROADMAP.md). Marketing must preserve the difference.

| Status | What may be said | What must not yet be implied |
|---|---|---|
| Prototype scope | The developer prototype is scoped to demonstrate a quiet related-test suggestion after an explicit save, with a destination and checkable reason. | That the full VS Code product is publicly released, supports every repository, or already saves a measured amount of time. |
| Pilot target | The intended meeting-note workflow produces source-linked facts, a draft, a field-level database preview, and an explicit approval step. | That the complete connector and write flow is production-ready, works with every notes/database tool, or has achieved the `<3 minute` target. |
| Product vision | Butler is designed to learn opt-in routines and prepare bounded cross-tool handoffs. | That general autonomous execution, team sharing, enterprise administration, or broad site automation exists. |
| Security architecture | Learning is designed to be off by default; workflow memory is local-first; browser capture is explicit; external writes require approval. | “100% private,” “fully offline,” “zero data leaves the machine,” or “secure because open source.” A hosted LLM or connector can still transmit task data. |

Use **“local-first,” not “local-only,”** unless the selected model and every connector are genuinely local. Publish a simple data-flow diagram for each supported configuration.

### 2.2 The obvious positioning is already crowded

This is a reason to sharpen the strategy, not to add more adjectives.

- [Superhuman Go](https://superhuman.com/go) already claims proactive assistance in existing tools, custom agents, connectors, meeting follow-up, and approval before action. “Proactive AI where you work” and “no prompt required” are not sufficient differentiators.
- [Notion AI Meeting Notes can trigger Custom Agents](https://www.notion.com/releases/2026-07-31) to update project trackers, post recaps, and file tickets. “Meeting notes to project update” is not, by itself, a unique product or message.
- Microsoft 365 Copilot already covers meeting follow-up and project-update use cases for Microsoft-centred organisations. Competing for an all-Microsoft customer without a specific unmet need would be inefficient.
- [Lindy](https://www.lindy.ai/), [n8n](https://n8n.io/ai/), and other agent platforms already offer approval or oversight mechanisms. “Human in the loop” is not unique; Butler must prove the whole chain from explicit capture and citations to editable plan, field preview, named approval, audit, and rollback.
- Coding products compete for the next action inside the editor. Cursor’s [online-RL write-up](https://cursor.com/blog/tab-rl) explicitly optimises when *not* to suggest; its reported model made 21% fewer suggestions and had a 28% higher accept rate. “Butler is selective” must be demonstrated, not asserted.
- The name is crowded: [Hello Butler](https://hellobutler.app) sells an AI assistant that prepares work and asks before changes, while [Hexpy’s open-source Butler](https://github.com/Hexpy-Games/butler) describes a local personal agent that asks before it acts. This is a discoverability and potential legal-clearance issue, not a conclusion about trademark rights.

**Strategic consequence:** Butler cannot win as a smaller general assistant. It must win one narrow job through measurably better timing, evidence, restraint, and local control.

### 2.3 The main competitor is the current habit

For developers, the alternative is `Cmd+P`, test explorer navigation, editor tabs, memory, and established repository conventions. For EAs, it is a template, copy/paste, a native suite agent, or asking a colleague. These alternatives are familiar and often free.

Every demo and pilot must therefore compare against **the user’s actual current workflow**, not against an artificially slow copy/paste exercise. If native navigation or a suite’s built-in agent wins, record that result and change the wedge.

---

## 3. Value proposition: the deep version

### 3.1 The real job is finishing the transition

A unit of work is often not finished when the artifact is produced. It is finished when the next person or tool has the context required to continue.

That transition contains four separate taxes:

1. **Remembering:** “What usually comes next?”
2. **Locating:** “Where is the test, checklist, project, or source?”
3. **Transferring:** “Which decisions, owners, paths, and results need to move?”
4. **Verifying:** “Is this the right destination, and what will change if I proceed?”

Most AI products reduce the cost of producing content. Butler’s opportunity is to reduce the cost of **remembering, locating, transferring, and verifying the handoff**. That is a smaller, clearer, and more defensible job.

A useful mental model is:

> **Perceived value = avoided transition work × repetition × confidence − setup − interruption − supervision − data risk.**

This explains the product choices:

- A once-a-month suggestion will not create a habit; a recurring handoff can.
- A plausible but unverifiable suggestion increases supervision rather than reducing it.
- A useful cue at the wrong moment has negative value.
- A workflow builder can recreate the prompt tax Butler is meant to remove.
- Broad capture may improve context while increasing perceived data risk enough to destroy adoption.

Microsoft’s Human–AI Interaction guidance similarly says to [time proactive services according to task and context](https://www.microsoft.com/en-us/haxtoolkit/guideline/time-services-based-on-context). Butler’s silence, abstention, and explicit capture are therefore part of the value proposition—not limitations to apologise for.

### 3.2 The emotional and professional value

The functional benefit is less manual context carrying. The deeper benefits are:

- **Relief:** fewer open loops to hold in working memory.
- **Continuity:** stay with the task rather than reconstructing it in another tool.
- **Agency:** receive help without surrendering the decision.
- **Professional reliability:** follow through without relying on memory or a patchwork of reminders.
- **Trust:** inspect what was observed, taught, authorised, and done.

For an EA, reliability matters more than novelty. A fast but incorrect owner, deadline, or database write creates executive-visible rework. For a developer, one wrong destination can cost more attention than several correct suggestions save. Marketing should optimise for **earned trust per suggestion**, not engagement.

### 3.3 The positioning statement

> **For people whose work repeatedly moves between files and tools, Butler is a local-first workflow companion that prepares a concrete next step with checkable evidence and explicit approval. Unlike a general chat assistant or autonomous agent, Butler stays quiet when it has nothing useful to offer and never treats a proposal as permission to act.**

The category phrase to test is **“verifiable workflow handoffs.”** The product noun remains **“workflow companion.”** “Local-first” is a meaningful qualifier for technical and privacy-sensitive buyers, but should be explained in plain language for EAs: “your routines and credentials stay on your Mac; task data is shared only with the services needed for a run.”

### 3.4 Segment-specific promises

| Audience | Lead promise | Supporting proof | Primary CTA |
|---|---|---|---|
| Developer | **Your next file, ready when you save.** | Exact destination; deterministic naming-convention reason; no typing-time trigger; no test execution or file edit; opt-in learned routines. | **Try the developer preview** |
| Executive assistant | **Your meeting notes, carried into the project record—with every fact linked and every write approved.** | Source spans; editable plan; owner/date/risk extraction; field-level diff; named Approve action; audit trail. | **Apply for the EA workflow pilot** |
| Executive / operations sponsor | **More reliable follow-through without another system of record.** | Works across existing tools; explicit permissions; reviewable outcomes; no autonomous sending, deletion, or payment. | **Sponsor a two-week team pilot** |
| Security / IT reviewer | **Narrow context, local control, and inspectable execution.** | Minimal browser permissions; macOS Keychain; local workflow memory; typed tools; approval and audit boundaries. | **Review the security and data-flow brief** |

### 3.5 Message house

**Roof:** *Your work, one step ahead.*

**Core promise:** *The next step, prepared with evidence and your approval.*

**Four pillars:**

1. **Right moment:** natural breakpoints and explicit capture, not keystroke surveillance.
2. **Concrete next step:** a real file, field, plan, or draft—not “How can I help?”
3. **Checkable evidence:** exact paths, source citations, observation counts, and diffs.
4. **Human authority:** preview, edit, cancel, approve, disable, forget, and audit.

**Proof style:** unedited task recordings, public fixtures, comparison results, permission manifests, and customer-approved workflow evidence.

**Personality:** calm, precise, useful, candid about failure. Never magical, servile, breathless, or militaristic.

### 3.6 Creative platform

Use **“The next step, not another chat.”** as the launch creative idea. Alternative campaign lines for testing:

- **Less remembering. More finishing.**
- **The follow-up is part of the work.**
- **Silence is a feature.**
- **Help that waits for your decision.**
- **Nothing posted. Nothing guessed. Just ready.**

Do not use all lines together. The landing page gets one hero, one product demonstration, and one CTA per audience.

Three repeatable demonstrations:

1. **Developer, 15 seconds:** save `totals.ts` → quiet `Butler · 1` → exact test and reason → explicit open.
2. **EA, 45 seconds:** invoke capture on a sanitised meeting note → inspect linked decisions and owners → review the project-field diff → approve → view what changed and what did not.
3. **Trust, 10 seconds:** type with no interruption → Butler abstains on ambiguous input → disable learning → show that local history is forgotten.

Publish failures as well as successes. “Where Butler chose not to suggest” is more distinctive content than another polished AI success reel.

### 3.7 Claims to retire

Do not lead with:

- “Grammarly for workflows” (useful internal analogy, weak external differentiation);
- “an AI chief of staff for everyone”;
- “fully autonomous”;
- “reads everything so you do not have to”;
- “zero setup” for the entire product (reserve it for a genuinely zero-setup deterministic suggestion);
- “saves X hours” before a measured study;
- “hallucination-free,” “always accurate,” or “enterprise-ready”;
- “replaces your EA” or “replaces your workflow”;
- “open source, therefore secure.”

---

## 4. Beachhead audiences and buying journeys

### 4.1 Developer ICP

**Best first profile:** a macOS developer or maintainer using desktop VS Code or Cursor on a TypeScript repository with recognisable `src/` and `tests/` conventions, frequent source-to-test transitions, and an interest in privacy, open source, or calm tooling.

**Champion:** senior IC, open-source maintainer, developer-experience lead, or engineering manager who still codes.

**High-intent triggers:**

- repeatedly opens a related test after saving implementation code;
- follows a source file with a release checklist or runbook;
- dislikes intrusive completions or broad agent permissions;
- maintains contributor tooling or editor extensions;
- wants local, inspectable personal routines rather than another hosted profile.

**Disqualifiers for the first release:** Windows/Linux-only, web-only VS Code, untrusted/remote workspaces, no recurring file transition, or a primary desire for autonomous code generation.

**Objections and answers:**

| Objection | Required answer |
|---|---|
| “`Cmd+P` already does this.” | Run a counterbalanced task comparison. If it is not faster or more reliable for the target convention, do not claim value. |
| “Another badge will distract me.” | Show silence during typing, one-candidate caps, dismissal, pause, and abstention. Measure dismissals and wrong opens. |
| “What source code do you upload?” | Show the data-flow and event schema: no source text, keystrokes, terminal output, credentials, Git history, or raw paths in product metrics. |
| “Why not use Cursor/Copilot?” | Butler is not competing to generate code. Its test is whether it completes a specific file/tool handoff with less context carrying. |

**Activation:** first correct suggested destination opened within the first day. **Habit:** accepted useful handoffs in at least three of the next four weeks. **Advocacy:** a user submits a fixture, contributes a routine/recipe, or refers another developer after a successful run.

### 4.2 Executive-assistant ICP

**Best first profile:** a technically confident EA, executive operations partner, or chief of staff on macOS + Chrome who repeatedly turns meeting notes into updates across a *mixed* stack such as Notes/Google Docs plus Notion/Linear/Jira, supports one to five executives, and can participate in a supervised pilot without sharing live client secrets during discovery.

**Economic buyer:** the EA for an individual paid product; a founder, executive, chief of staff, or operations lead for a team pilot. **Blocker/influencer:** security, IT, or the executive whose data is involved.

**High-intent triggers:**

- recurring client calls, board/QBRs, leadership meetings, or project reviews;
- already has notes or a transcript—possibly from Otter, Fireflies, Fathom, Granola, Notion, or Copilot—but still manually reconciles decisions, owners, dates, risks, and actions into a project tracker;
- worries about missed follow-ups and being the integration layer between tools;
- cannot adopt a meeting recorder or broad screen-reading assistant because of executive/client expectations;
- wants source evidence and final say over every external change.

**Disqualifiers for the first release:** an entirely Notion-native workflow already served well by Notion agents; an entirely Microsoft workflow already served well by Copilot; Windows-only; a requirement for email sending, deletion, arbitrary web automation, or unattended action.

**Objections and answers:**

| Objection | Required answer |
|---|---|
| “A wrong update would embarrass me.” | Every extracted fact needs a source, every mapped field needs a preview, and nothing external writes before explicit approval. Measure edit distance and approval rate. |
| “A citation does not prove the proposed mapping is right.” | Correct. A source can support a fact while the owner, relative date, or destination project remains ambiguous. Butler must leave unsupported fields unresolved and demonstrate that behaviour on adversarial fixtures. |
| “My notes tool already summarises meetings.” | Butler is not selling another summary. Demonstrate the grounded transition into the actual destination and compare it with the native workflow. |
| “Can it read my executive’s whole calendar/inbox?” | The initial workflow uses explicit, narrow capture; it does not require passive inbox, screen, microphone, or clipboard monitoring. |
| “Is client information sent to a model?” | Answer per configuration. Name the provider, exact task data sent, retention terms, and local alternatives; never respond with a generic privacy slogan. |
| “Will it post or send something?” | The v1 scope excludes email/message posting and record deletion. Approval for one bounded write is not permission for any other effect. |

**Activation:** one sanitised or authorised meeting note becomes a correct, approved project update. **Habit:** the same workflow is reused at least weekly for four weeks with stable or decreasing edits. **Advocacy:** the EA invites an executive sponsor, refers a peer, or agrees to a named/anonymised case study.

### 4.3 Keep the two motions operationally separate

| Dimension | Developer motion | EA motion |
|---|---|---|
| Distribution | Open source, marketplace, technical communities, creators | Practitioner communities, associations, LinkedIn, workshops, direct referral |
| Sales | Self-serve preview | Concierge setup and supervised first run |
| First success | Correct related file opened | Correct project update approved |
| Proof | Task comparison, latency, acceptance, retention | Time to approved update, edit distance, source traceability, reuse |
| Content | Fixtures, extension internals, local-first engineering, evals | Sanitised workflow teardowns, executive-follow-up playbooks, trust guides |
| Community | GitHub + optional real-time developer chat | Private cohort, monthly clinic, email and partner events |
| Monetisation learning | Free local product; future team/enterprise pull | Paid-pilot and team-value interviews after repeated successful use |

---

## 5. Competitive strategy

| Alternative | Their strength | Where Butler can win | Where Butler should not fight |
|---|---|---|---|
| [Pieces](https://pieces.app/) and local work-memory tools | Broad on-device memory, cross-app history, summaries, and developer integrations | Explicit-save events, opt-in routines, narrow context, and minimal retained observations instead of broad activity memory | Competing to remember everything or becoming another always-on activity recorder |
| Native editor search/test tools | Familiar, fast, already installed | A verified next destination at a natural breakpoint, especially learned transitions with no naming relationship | Generic file search, code completion, code generation |
| Cursor, Copilot, and coding agents | Rich code context and powerful generation | A narrow, low-interruption handoff that does not occupy `Tab`, edit code, or require a prompt | Broad autonomous coding |
| Superhuman Go and general work agents | Broad surfaces, connectors, proactive agents, existing distribution | Minimal capture, local workflow memory, strict abstention, inspectable open implementation, one excellent handoff | “Works everywhere,” agent stores, broad assistant feature counts |
| Notion / Microsoft suite AI | Native data, integrated meeting notes and actions, suite distribution | Mixed-tool workflows, user-controlled capture, cross-suite destination previews, local-first routines | Customers whose entire workflow is already satisfied inside one suite |
| Meeting-note and transcription tools | Recording, transcription, summaries, templates | Starts from explicitly selected notes and completes a reviewable downstream handoff without recording the meeting | Transcription quality and meeting-bot features |
| Zapier, n8n, Relay, and automation builders | Large connector ecosystems and deterministic automations | Learns/teaches a personal transition in context, with no flow-building ceremony for the first wedge | General integration breadth and complex enterprise orchestration |
| Templates and copy/paste | Free, flexible, understood | Less re-keying plus evidence, field validation, approval, and audit | One-off tasks and users who do not experience repeated pain |

### Defensibility after the idea is copied

Assume competitors can copy the chip, side panel, prompts, and launch video. Butler’s defensibility must come from assets that improve through focused execution:

1. **Trust record:** published safety tests, transparent incidents, reliable abstention, and honest reports.
2. **Evaluation depth:** realistic workflow fixtures, adversarial tests, and regression data across timing, ambiguity, permissions, and corrections.
3. **Personal fit:** user-controlled local routines and correction loops that improve without building a central behavioural profile.
4. **Connector quality:** schema-aware, approved, recoverable handoffs rather than a large number of fragile demos.
5. **Community distribution:** maintainers, practitioners, recipes, and contributors who trust the project.
6. **Calm interaction expertise:** knowing when *not* to act is a product capability, not a copywriting line.

Open source can accelerate several of these. It does not create them automatically.

---

## 6. Where to reach developers

Audience sizes change and platform-reported counts do not equal reachable buyers. The tiers below therefore indicate **priority**, not an unverified reach claim. Confirm current member counts, rules, rates, and contact policies before spending.

### 6.1 Large groups and distribution venues

| Priority | Group / venue | Why it fits | Best activation |
|---|---|---|---|
| P0 | [GitHub](https://github.com/) and GitHub Discussions | Developer home, inspectable code, issues, fixtures, releases, contributions | Public roadmap, reproducible demo, good first issues, eval challenges, release notes |
| P0 | [VS Code Marketplace](https://code.visualstudio.com/api/working-with-extensions/publishing-extension) and [Open VSX](https://open-vsx.org/publish) | High-intent installation surfaces for VS Code and compatible editors | Search-focused listing for related tests/workflow navigation; 15-second demo; five-minute quickstart; explicit permissions/privacy notes |
| P0 | [Chrome Web Store](https://developer.chrome.com/docs/webstore/publish) | Trusted MV3 distribution and an opportunity to prove restrained permissions | Explain the macOS companion relationship, narrow host access, and privacy disclosures; submit early because review timing varies |
| P0 | [Console](https://console.dev/selection-criteria) | Readers explicitly seek new developer tools; its criteria favour self-serve, documented, privacy-conscious power-user tools | Submit a self-serve preview with version, quickstart, and permission model. Reviews are independent and cannot be sponsored; test separate text ads only after conversion is proven |
| P0 | [Hacker News / Show HN](https://news.ycombinator.com/showhn.html) | Dense technical audience that rewards inspectable products and candid engineering | “Show HN” with working code, local-first architecture, limitations, and a benchmark—not a waitlist. The founder must write the submission and comments: [HN prohibits generated or AI-edited text](https://news.ycombinator.com/newsguidelines.html), automated posting, and vote solicitation |
| P0 | [Local-First Conf](https://localfirstconf.com/) and [localfirst.fm](https://www.localfirst.fm/) | Concentrated builders and researchers interested in user agency and local data | Technical teardown of consent generation, local routines, and data flow; contribute evidence before pitching sponsorship |
| P1 | [Changelog](https://changelog.com/) | Open-source and software-engineering audience | Maintainer interview about approval boundaries and quiet UX once a real release and external users exist |
| P1 | [devtools.fm](https://www.devtools.fm/guests) | Maker-focused show about developer tools and their creators | Apply with the save-trigger architecture, local-learning tradeoffs, and honest failures |
| P1 | [Syntax](https://syntax.fm/) | Web developers with strong interest in practical tooling | Short, specific developer workflow story; no generic AI pitch |
| P1 | [Latent Space](https://www.latent.space/) | AI engineers interested in agent UX, evals, and local systems | Technical evaluation article: proactive timing, abstention, and correction-driven routines |
| P1 | [DEV Community](https://dev.to/) and personal engineering blogs | Searchable technical tutorials and build-in-public distribution | Reproducible “building an off-keystroke VS Code suggestion” series with source and failures |
| P1 | [r/vscode](https://www.reddit.com/r/vscode/), [r/macapps](https://www.reddit.com/r/macapps/), and relevant language/tool subreddits | Direct user feedback and use-case language | Ask for workflow critique first; follow each community’s self-promotion rules; do not cross-post identical launch copy |
| P1 | [Mac Power Users](https://www.relay.fm/mpu), [MacStories](https://www.macstories.net/), and [AppStories](https://appstories.net/) | Mac automation and productivity audiences spanning developers and executive operations | Real Mac workflow, Shortcuts/App Intents detail, accessibility, and privacy; useful for the later macOS release |
| P2 | [Product Hunt](https://www.producthunt.com/launch) | Launch discovery and social proof | Coordinate only after activation is reliable; route developers and EAs to separate landing pages |
| P2 | FOSDEM, local-first meetups, developer meetups, and open-source events | High-trust demos and contributor recruitment | Live failure-inclusive demo and a contributor workshop; prioritise speaking over booth spend |

**Community rule:** become useful before announcing. Answer navigation/privacy questions, publish a fixture, or contribute to an existing discussion. Never use automated engagement, sock-puppet upvotes, undisclosed employee posts, or scraped member lists.

### 6.2 Developer influencer and expert prospects

These are **fit hypotheses, not claimed partners or endorsements**. Start with a small number of highly relevant relationships rather than a large paid creator blast.

| Prospect | Relevance | Realistic ask |
|---|---|---|
| [Martin Kleppmann](https://martin.kleppmann.com/) and the local-first research community | Local-first architecture and user agency | Technical critique or research discussion; do not treat as a conventional paid promotion target |
| [Johannes Schickling / localfirst.fm](https://www.localfirst.fm/) and [Adam Wiggins / Local-First Conf](https://localfirstconf.com/) | Niche validators for local-first implementation and community norms | Architecture discussion, guest appearance, or future lab/conference demo with real limitations |
| [Simon Willison](https://simonwillison.net/about) | Independent open-source developer covering LLMs, coding agents, local models, and AI security | Ask for inspection of the threat model, permission boundaries, and save-trigger demo; he accepts sponsorship but not payment for editorial topics |
| [Anthony Fu](https://antfu.me/) | Open-source maintainer, developer tooling, TypeScript ecosystem | Maintainer feedback on contributor experience and extension ergonomics |
| [Sindre Sorhus](https://sindresorhus.com/) | Prolific macOS/open-source developer | Candid product critique and macOS distribution/UX feedback |
| [Burke Holland](https://www.youtube.com/@BurkeHolland) | Hands-on VS Code and AI-workflow creator | Request a comparison with Copilot Next Edit Suggestions; his GitHub/Copilot focus is a relevant conflict, so do not expect endorsement |
| [Kent C. Dodds](https://kentcdodds.com/) | Testing and developer workflow education | Educational source-to-test workflow teardown, only if the product demonstrably helps |
| [Cassidy Williams](https://cassidoo.co/) | Developer tools, newsletters, broad builder audience | Demo or newsletter consideration after a polished public release |
| [swyx / Latent Space](https://www.latent.space/) | AI engineering, agents, and evaluation | Data-backed discussion of timing, abstention, and eval design |
| [Gergely Orosz / The Pragmatic Engineer](https://blog.pragmaticengineer.com/) | Senior engineering audience and productivity analysis | Pitch only a substantiated engineering-productivity result, not an early generic launch |
| [Federico Viticci / MacStories](https://www.macstories.net/) | Deep macOS automation coverage | Review-ready Mac app with distinctive native integrations and accessible workflows |

For later scale, selected **publisher-reported rather than independently audited** audiences include [Console](https://console.dev/advertise) at 30k+ subscribers, [Changelog](https://changelog.com/sponsor) at 100k developers weekly and 650k monthly listens, [TLDR Dev / AI](https://advertise.tldr.tech/audiences/software-developers) at 470k and 1.15m subscribers respectively, [Latent Space](https://www.latent.space/about) at 204k+ subscribers, and [Pragmatic Engineer](https://newsletter.pragmaticengineer.com/about) at 1.1m+ subscribers. Pragmatic Engineer does not offer ordinary newsletter sponsorships; a topic must be genuinely newsworthy. Recheck every media kit before purchase.

Use micro-creators and maintainers with a few thousand *relevant* followers alongside this list. They often produce better design feedback and higher-intent installations than a broad celebrity placement. Score every prospect on **audience fit, trust, demonstrated topic interest, activation potential, and cost**, in that order.

A good partner brief allows an unedited opinion, includes no claim script, discloses compensation, and measures activated users rather than clicks.

---

## 7. Where to reach executive assistants

EA adoption is trust-led. A recommendation from a respected EA educator or peer is likely to be more valuable than a generic productivity advertisement. Do not frame the product as replacing assistants; position it as removing re-keying so the EA can exercise judgment and manage stakeholders.

### 7.1 Associations, communities, events, and media

| Priority | Group / venue | Why it fits | Best activation |
|---|---|---|---|
| P0 | [The EA Campus](https://theeacampus.com/) — Nicky Christmas | Practical AI education; the official site reports 30k+ newsletter subscribers and 10k+ assistants at live events annually | Co-design a hands-on AI-workflow session; offer the control checklist and recruit a Mac + project-DB pilot |
| P0 | [EA How To](https://eahowto.com/) — Alicia Fairclough | Peer-led EA resources, monthly webinars, replays, and a premium community | Co-host a free webinar with the common fixture, then offer qualified members office hours and a separate opt-in pilot |
| P0 | [Chief of Staff Network](https://www.chiefofstaff.network/) | High concentration of operating-cadence owners; official site reports 900+ network members and 35k+ newsletter subscribers | Applied member workshop using a synthetic executive meeting and sandbox DB; recruit 8–12 operators before considering a large event partnership |
| P0 | [Operations Nation](https://www.operationsnation.com/) | Startup/scale-up operations leaders; official site reports 800+ members and 70+ yearly events | Host an “Auditable AI Ops” meetup using conflicting notes, unresolved fields, schema validation, and rollback |
| P0 | [Ask a Chief of Staff](https://askachiefofstaff.com/) — Clara Ma | High-trust operator network; official site reports 500+ Chiefs of Staff and programmes across 10+ cities | Offer a private no-pitch review for Clara and selected mentors, then one-to-one design-partner recruitment; never scrape or mass-message members |
| P0 | [Nova Chief of Staff](https://www.novachiefofstaff.com/) — Maggie Olson | Strong EA-to-CoS bridge and existing AI-policy/notetaking education | Propose a Nova Chat on “AI can draft the update; who is accountable for the write?” plus an optional applied lab |
| P1 | [Leader Assistant](https://www.leaderassistant.com/) — Jeremy Burrows | EA leadership and practical AI education; official site reports 14k+ email subscribers and 1.1m+ cumulative podcast downloads | After independent product review, pitch an episode/Academy lab called “Why the meeting summary is only halfway done” |
| P1 | [Executive Support Media](https://executivesupportmedia.com/) / ES Tech — Lucy Brazier OBE | International senior-assistant reach; the organisation reports 150k+ administrative professionals across its social communities | Pitch a practical ES Tech session with a verification checklist. The magazine carries no advertising/promotional content, so do not request an advertorial |
| P1 | [International Association of Administrative Professionals (IAAP)](https://www.iaap-hq.org/) | Professional development, certification, and local chapters | Test a CAP-aligned AI-verification module with a local chapter before buying national reach |
| P1 | LinkedIn role-based outreach and EA peer groups | Precise champion and sponsor targeting | Personalised invitation to a small workflow clinic; never mass-scrape or send generic AI pitches |
| P2 | [ASAP](https://www.asaporg.com/), [EA Ignite](https://www.eaignite.com/), and [APC](https://www.apcevent.com/) | ASAP reports 132k+ members/community reach and says 74.2% of EA Ignite Spring 2026 attendees influence purchasing | Use an educational webinar/AI Hotspot after evidence; measure Mac-and-DB-qualified pilots rather than badge scans |
| P2 | [The PA Show](https://www.thepashow.com/) and regional EA events | The official 2027 event page expects 3k+ senior executive-support professionals | Exhibit only after smaller-community conversion; run a five-minute “spot the unsupported field” demonstration with consent-based lead capture |
| P2 | [OfficeNinjas](https://www.officeninjas.com/) and [COO Alliance](https://cooalliance.com/) | Team-based admin transformation and senior economic-buyer access | Approach with a guided team pilot and verified organisational case, not an individual-product launch |

The best initial offer is not “book a demo.” It is **“Bring one sanitised recurring meeting workflow; leave with a handoff map, a risk checklist, and a measured comparison.”** This delivers value even if Butler is not yet the right product. Audience figures above are first-party, self-reported claims reviewed on 2026-12-02, not independently audited reach or expected lead volume.

### 7.2 EA influencer and educator prospects

| Prospect | Relevance | Realistic ask |
|---|---|---|
| [Nicky Christmas / The EA Campus](https://theeacampus.com/) | Practical AI, Copilot, and career education for assistants | Co-design a workshop and ask whether Butler reduces or merely relocates review work |
| [Alicia Fairclough / EA How To](https://eahowto.com/) | Peer-led EA education, webinars, and practical AI resources | Free educational webinar plus an opt-in Mac/project-DB clinic for qualified members |
| [Jeremy Burrows / Leader Assistant](https://www.leaderassistant.com/speaking/) | Longtime C-suite EA, author, trainer, and podcast host working in AI | Let him test the adversarial fixture before proposing a verification-and-follow-through episode/lab |
| [Lucy Brazier OBE / Executive Support](https://executivesupportmedia.com/about-us/) | Global EA media, professional standards, and events | Request a governance critique; pursue ES Tech only if the material meets that bar |
| [Maggie Olson / Nova Chief of Staff](https://www.novachiefofstaff.com/) | Founder and former first Chief of Staff to T-Mobile Business Group’s president | Nova Chat on accountable AI execution and the distinction between drafting and authorising a write |
| [Clara Ma / Ask a Chief of Staff](https://askachiefofstaff.com/) | Founder and former Chief of Staff at Hugging Face | Private operator red-team with a few mentors, focused on where review remains necessary |
| [Scott Amenta / Chief of Staff Network](https://www.chiefofstaff.network/about-us) | Longstanding Chief of Staff research, education, and network leadership | Co-develop a partner workshop or research note on verified meeting-to-execution workflows |
| [Annie Croner / The Whole Assistant](https://www.wholeassistant.com/) | Former EA, coach, and strategic-partnership educator | Test whether Butler creates capacity without weakening judgment, confidence, or executive trust |
| [Rachael Bonetti](https://www.rachaelbonetti.com/) | Senior-EA educator with nearly three decades supporting CEOs and Chairs | APAC workshop on discretion, judgment, and verified organisational follow-through |
| [Chrissy Scivicque / Eat Your Career](https://eatyourcareer.com/) | Project-management and administrative-career educator | Red-team the “automation without losing control” lesson and define the human checkpoints |

Before outreach, verify each person’s current role, partnership policy, audience, and recent content. Do not infer endorsement from inclusion here. Paid placements must be disclosed; editorial independence is non-negotiable.

### 7.3 The trust asset every EA campaign needs

Create a two-page **Executive Workflow Trust Brief** containing:

- what Butler captures and what it never captures;
- where workflow memory and credentials live;
- which model/provider receives which task fields in each configuration;
- retention and deletion behaviour;
- connector permissions and write boundaries;
- an example source-cited extraction and field-level diff;
- recovery, rollback, and audit behaviour;
- known limitations and current release status;
- a security contact and responsible-disclosure link;
- a checklist the EA can review with their executive or IT team.

This brief is a lead-generation asset and a sales-enablement requirement. It should be more prominent than a generic AI features page.

### 7.4 Use an adversarial fixture before asking for endorsements

The happy-path “Client call — December 1” fixture is useful for a demo but insufficient for trust. Create a reusable sanitised benchmark containing a decision and a non-decision, an ambiguous owner, a relative due date, conflicting status statements, two similarly named projects, and a requested field with no supporting evidence.

The expected result must visibly leave uncertain fields unresolved, cite supported facts, describe schema/destination problems, and prevent every write until approval. Let educators and design partners inspect this fixture before asking them to teach or recommend Butler. Track field accuracy, unsupported-field rate, citation coverage, edit rate, and rollback success—not only source-traceability coverage.

---

## 8. Primary lead-generation engine

### 8.1 The core motion: workflow teardown → supervised success → proof → referral

This is the primary engine for both segments.

1. **Find a repeated handoff.** Recruit from a specific repository convention or recurring meeting workflow, not a broad job title alone.
2. **Map the current behaviour.** Record steps, tools, frequency, errors, and verification before showing Butler.
3. **Run a baseline.** Compare normal navigation or the current meeting-update process.
4. **Supervise the first Butler run.** Use a fixture or sanitised data where appropriate.
5. **Repeat without founder help.** The second and fourth runs reveal more than the first “wow.”
6. **Publish consented proof.** Include failures and edits, not only elapsed time.
7. **Ask for one specific referral.** “Who else repeats this exact handoff?” is stronger than “Please share Butler.”

### 8.2 Developer acquisition plays

**Play D1 — Related-test repository audit**

- Identify open-source TypeScript repositories with clear source/test conventions and permissive contribution norms.
- Run Butler only locally on a fixture or authorised clone.
- Offer a useful issue/PR or a short navigation benchmark; do not file promotional issues.
- Invite the maintainer to an unedited 15-minute comparison.
- Convert successful fixtures into public regression tests with permission.

**Play D2 — Build the trust layer in public**

Publish a weekly technical artifact:

- a wrong/ambiguous suggestion Butler rejected;
- a race-condition regression test;
- a permission-manifest explanation;
- a local-learning consent/deletion demonstration;
- an accessibility test;
- a comparison where the status quo won.

Each piece ends with a reproducible repository link and one contributor request. This creates search, community, and product evidence simultaneously.

**Play D3 — Fixture and routine gallery**

Create a community-reviewed gallery of deterministic fixtures and, later, explicitly exported/sanitised routines. Every entry needs scope, evidence, tests, and permissions. Do not accept recipes containing credentials, client content, private paths, or hidden external effects.

**Play D4 — Maintainer co-builds**

Recruit five maintainers to define one handoff each. Give direct engineering access, not swag. Success is a retained maintainer and a reusable test—not a post about the partnership.

### 8.3 EA acquisition plays

**Play E1 — Meeting-to-project clinic**

- Partner with one EA educator or association at a time.
- Cap the session at 8–12 participants.
- Use the canonical sanitised “Client call — December 1” fixture for the happy path and the §7.4 adversarial fixture for verification.
- Map decisions, owners, dates, risks, action items, and destination fields; leave unsupported or ambiguous fields unresolved.
- Show exactly what leaves the machine and what requires approval.
- Offer a two-week pilot to qualified Mac + Chrome participants.

**Play E2 — Two-week design-partner pilot**

- Week 0: map one recurring meeting and get executive/security consent.
- Week 1: three supervised runs using sanitised then authorised data.
- Week 2: independent runs, edit-distance review, sponsor interview, and continuation decision.
- Charge only when the delivered scope and product reliability justify it. A paid pilot should filter for commitment, not disguise free research as revenue.

**Play E3 — Executive/EA pair referral**

After repeated successful runs, ask the EA to review the Trust Brief with their executive. The sponsor conversation focuses on reliable follow-through, narrow permissions, and no system migration. Ask each satisfied pair for one peer pair with the same workflow.

**Play E4 — High-intent search content**

Build a small set of genuinely useful pages rather than an AI content farm:

- meeting notes to project update checklist;
- how to verify AI-extracted owners and deadlines;
- meeting follow-up without a meeting recorder;
- Notion versus mixed-tool meeting workflows;
- executive-assistant AI privacy and approval checklist.

Use real templates, downloadable worksheets, and transparent product comparisons. CTA: apply for the workflow clinic.

### 8.4 Outreach copy

**Developer:**

> Your repository has a clear source/test convention, so I’m testing a tiny local VS Code handoff: after an explicit save, Butler offers the exact related test with a checkable reason. It does not read source text into telemetry, run the test, or edit the file. Would you be open to a 15-minute comparison against your normal navigation? If `Cmd+P` wins, we want to publish that result.

**EA:**

> I’m recruiting a small group of Mac + Chrome assistants who repeatedly turn meeting notes into project updates. Butler is designed to link each extracted decision/owner/date to the source, preview every project-field change, and wait for approval before writing. The first session uses a sanitised note—no executive or client data required. Would you be open to mapping one recurring workflow with me for 25 minutes?

**Partner:**

> We would like to create a useful session for your members, not a product pitch: a live meeting-to-project handoff, a privacy/approval checklist, and the failures as well as the successful run. We will provide an early build for your independent review and disclose any commercial relationship. Could we first ask you three questions about the follow-up problems your members actually report?

### 8.5 Lifecycle and referral

- Send email only with consent; separate product-update and marketing preferences.
- Developer lifecycle: install → fixture → first successful handoff → advanced routine → contributor invitation.
- EA lifecycle: clinic → Trust Brief → pilot setup → first approved update → fourth reuse → sponsor/case-study conversation.
- Ask for referral only after verified success, never immediately after installation.
- Do not use product content, paths, meeting text, or behavioural details to personalise marketing.
- Do not use session replay on workflow surfaces. Website analytics should be aggregate and product analytics separately consented and path-free.

### 8.6 Paid acquisition policy

For the first 90 days, limit paid spend to small message tests, clearly matched partner sponsorships, and retargeting only if consent and privacy requirements are met. Do not buy broad “AI assistant” search terms.

Scale a paid channel only when:

1. its cohort has the same activation and retention quality as founder-led users;
2. the exact landing-page promise matches a shipped capability;
3. fully loaded acquisition cost includes founder/sales time and pilot support;
4. payback assumptions use observed retention, not a spreadsheet lifetime value; and
5. the safety and support budget grows with acquisition.

---

## 9. A 90-day, evidence-gated launch plan

### Days 1–14: sharpen and instrument

**Product/marketing**

- Resolve the working-name clearance decision and secure the appropriate naming/domain handles before a public OSS announcement.
- Freeze one developer and one EA claim matrix: shipped, pilot, and vision.
- Produce separate developer and EA landing pages plus a security/data-flow brief.
- Record the 15-second developer demo and the sanitised EA target demo, clearly labelled by release status.
- Implement consented, path-free funnel measurement and a weekly cohort dashboard.
- Create the baseline benchmark kits.

**Recruitment**

- Conduct 15 developer and 15 EA problem interviews, with no demo in at least the first half.
- Recruit eight developers for counterbalanced navigation testing and five to eight EAs for the vertical pilot.
- Select two developer communities and two EA partners; ignore the rest until the first evidence exists.

**Gate:** proceed only if target users already repeat the handoff, describe a real cost, and agree to run the baseline.

### Days 15–30: prove first value

- Run the eight-person developer formative study; the existing product bar is at least 6/8 discovering and correctly interpreting the cue without mistaking it for a diagnostic.
- Run 5–10 EA pilot users against the product’s existing targets: under three minutes, ≥70% plan acceptance, ≥80% write approval, ≥90% extraction precision, 100% source traceability, zero unsafe actions, and ≥95% recovery success.
- Interview users after the second independent run, not only after onboarding.
- Begin the open-source release checklist in §13.
- Publish the first “what did not work” engineering note.

**Gate:** any focus theft, wrong-destination open, cross-root escape, unapproved write, or pre-consent learning pauses acquisition and triggers remediation. Do not market around a safety failure.

### Days 31–60: closed beta and repeatable proof

- Expand to approximately 25–50 developers and 8–12 EA teams, only through selected channels.
- Complete three maintainer co-builds and two EA partner clinics.
- Publish two case studies with baseline, edits, failures, and retention—not just testimonials.
- Start weekly developer office hours in GitHub and a biweekly EA cohort call.
- Open the repository when legal, security, documentation, and support readiness pass.
- Test the “verifiable handoff” message against “one step ahead” and segment-specific alternatives using qualified conversations and activation, not click-through alone.

**Gate:** a broad launch requires repeatable activation without founder intervention, acceptable week-two retention, and no unresolved severity-one safety/privacy issue.

### Days 61–90: coordinated public release

**Developer wave**

1. Public repository, release binary/extension, documentation, benchmark, and known limitations on the same day.
2. Show HN and founder-led technical post.
3. Personalised outreach to the selected creators/newsletters with no copied press blast.
4. Community-specific follow-ups that answer each audience’s norms; no identical cross-posting.
5. Product Hunt only if marketplace activation and support are stable.
6. Within 48 hours, publish questions, failures, and the first community fixes.

**EA wave, approximately one to two weeks later**

1. Partner-led case study and live clinic.
2. Open the next 8–12 team pilot cohort.
3. Publish the Trust Brief and an executive/EA walkthrough.
4. Begin paid-pilot discussions only for teams with repeated successful use.

**Scale decision:** choose the best one developer and one EA acquisition channel for the next quarter. Stop or redesign channels that produce attention without retained successful handoffs.

---

## 10. Community strategy

### 10.1 One project, two rooms

**Developer home: GitHub**

- Discussions for workflow ideas and support that benefits from search;
- Issues for reproducible defects, not general conversation;
- public roadmap and release notes;
- fixture/routine gallery;
- regular maintainer office hours;
- security reports through a private channel, never public issues.

Add Discord, Slack, or another chat only when existing conversation volume shows a need for synchronous support. An empty chat is not a community.

**EA home: facilitated design-partner cohort**

- small, confidential cohort calls;
- a monthly meeting-to-project clinic;
- email summaries and office-hour bookings;
- shared sanitised templates and checklists;
- clear rule that no executive/client content belongs in the group.

Do not force EAs into developer chat or ask developers to sit through operations webinars. Bring both together only around shared artifacts such as routines, connectors, and evaluation results.

### 10.2 Programming that creates belonging and utility

| Cadence | Developer | EA |
|---|---|---|
| Weekly | One tested fixture/failure note; triage and roadmap update | Pilot wins, failure clinic, and office hours during active cohorts |
| Biweekly | Maintainer pairing or contributor session | Small workflow teardown with one practitioner |
| Monthly | Public release review and community contribution recognition | Executive-follow-up masterclass with a trusted educator |
| Quarterly | Evaluation report, roadmap vote on non-security priorities, contributor retrospective | Anonymised reliability report and customer council |

Recognise reproduction cases, documentation, accessibility reviews, security reports, and negative test results as contributions. Do not rank community value by code volume.

### 10.3 Growth loops

1. **Fixture loop:** user reproduces a handoff → fixture improves Butler → contributor gets credit → another user with the same pattern discovers the fixture.
2. **Proof loop:** pilot produces measured result → partner teaches it → qualified users join the next cohort → more evidence.
3. **Connector loop:** developer contributes a typed connector → new workflow becomes possible → connector users contribute fixtures and corrections.
4. **Routine loop (future and explicit only):** user exports a sanitised routine → another user imports and reviews it → both contribute improvements. Never silently upload local routines.
5. **Executive-pair loop:** EA demonstrates a reliable approved update → executive sponsor sees the audit → sponsor introduces another EA/executive pair.

Avoid rewards for raw referrals, stars, or invitation counts. Reward retained, successful use and useful community contributions.

### 10.4 Community health metrics

- activated users per channel and their week-four retention;
- repeat participants in office hours/cohorts;
- median time to first maintainer response;
- external reproducible reports and accepted contributions;
- contributors who return within 60 days;
- fixtures/routines reused by someone other than their author;
- support burden per active team;
- percentage of case studies that include verified baseline and follow-up evidence.

Stars, downloads, server members, and impressions are secondary diagnostics.

---

## 11. Product-market-fit measurement

### 11.1 One north star, segmented by workflow

**North star:** *accepted useful handoffs per retained weekly active user*, reported separately for developers and EAs.

- **Developer useful handoff:** the suggested correct destination is explicitly opened; wrong opens and immediate reversals are quality failures. Keep metrics path-free.
- **EA useful handoff:** the user approves a source-grounded update that completes without unapproved effects; edits and recovery are retained as quality context.

Do not combine the segments into one engagement number. A file open and a database write have different risk and value.

### 11.2 Funnel definitions

| Stage | Developer | EA |
|---|---|---|
| Reach | Qualified visitor, maintainer, or creator audience member | Qualified association member, event attendee, or direct prospect |
| Lead | Requests preview, clones repo, or joins benchmark | Attends clinic or maps a recurring workflow |
| Activated | First correct suggested destination opened | First correct source-grounded project update approved |
| Habit | Useful handoffs in at least 3 of 4 weeks | Same workflow reused weekly for 4 weeks |
| Retained | Active in week 4 and week 8 cohorts | Active team in week 4 and week 8 cohorts |
| Revenue | Future team/admin demand or support commitment | Paid continuation or explicit paid-team pilot |
| Advocate | Reusable contribution or qualified referral | Peer referral, sponsor introduction, or consented case study |

### 11.3 Product and safety scorecard

**Developer**

- eligible opportunities, cues shown, previews opened, dismissals, targets opened, and expiries—with separate denominators;
- time to correct destination versus normal navigation;
- mistaken opens and wrong destinations;
- unaided cue discovery and diagnostic confusion;
- deterministic versus learned suggestion acceptance;
- week-one, week-four, and week-eight retention;
- latency, focus theft, cross-root escape, and pre-consent learning incidents.

**EA**

- time from source note to approved update;
- plan acceptance and write approval;
- extraction precision, unsupported-field rate, and 100% source traceability for supported facts;
- field/mapping accuracy on ambiguous owners, relative dates, conflicting notes, and duplicate projects;
- edit distance by field and by repeated run;
- workflow reuse and independent completion;
- failed-run recovery and rollback correctness;
- unapproved writes (always zero);
- executive/security objections by reason.

### 11.4 PMF experiments and kill criteria

| Hypothesis | Experiment | Advance when | If it fails |
|---|---|---|---|
| Developers prefer a quiet related-test handoff to normal navigation | Counterbalanced tasks plus a two-week field pilot | At least 6/8 interpret the cue, correct-target performance improves without wrong opens, and pilot users return independently | Make it on-demand, narrow the repository convention, or stop the developer wedge; do not add louder UI |
| Local learned transitions add value beyond deterministic rules | Opt-in pilot comparing deterministic and learned candidates | Users recognise learned routines, accept them repeatedly, and report missing them when off | Keep deterministic rules; postpone “learns how you work” marketing |
| EAs value grounded cross-tool handoffs beyond native summaries | Two-week mixed-stack pilot with repeated runs | Existing product quality gates pass and most pilot teams reuse independently with stable/decreasing edits | Narrow to a different destination/vertical or stop competing with native suite agents |
| Explicit approval reduces rather than adds supervision | Measure review time, edits, approvals, and post-run checking | Users can state what happened and do not reopen every tool to verify | Improve evidence/diffs; do not remove approval to inflate completion |
| Open source increases qualified adoption and contribution | Compare source/channel cohorts and interview why users trusted/install | External users install successfully, contribute useful artifacts, and retain at least as well as closed pilot users | Fix packaging/docs/support before increasing launch reach |
| Practitioner partnerships are an efficient EA channel | Two clinics with tracked pilot activation and retention | Partners produce qualified, retained teams at support-adjusted acquisition cost below broad outbound/paid tests | Change the offer/partner rather than buying a larger audience |

Use the “How disappointed would you be if Butler disappeared?” survey only after users have real experience, and analyse it by segment. A common reference point is 40% answering “very disappointed,” but neither that number nor a waitlist should override weak retention, poor quality, or a tiny biased sample.

### 11.5 What PMF looks like

Evidence is converging when:

- users return without founder prompting;
- the same workflow repeats and corrections decrease;
- users accurately explain what Butler did and did not do;
- disabling Butler produces a recognisable return of manual context carrying;
- referrals come from successful use rather than incentives;
- acquisition cohorts retain similarly across at least two channels;
- support load is sustainable; and
- EA users accept a paid continuation without requiring a new bespoke feature each week.

No single launch, survey, or star count establishes PMF.

---

## 12. Budget and operating capacity

The following are **USD planning envelopes**, not vendor quotes. They exclude core product engineering salaries. Re-price locally and stage commitments against gates.

| Item | Lean founder-led 90 days | Focused launch 90 days | Notes |
|---|---:|---:|---|
| Research, design-partner incentives, accessibility review | $1k–$4k | $4k–$10k | Pay for participant time; do not condition incentives on positive feedback |
| Landing pages, demo production, case studies | $2k–$6k | $6k–$15k | Prioritise real product capture over brand films |
| Developer relations and community support | Founder time | $8k–$25k contract allocation | A public repo without response capacity damages trust |
| EA partner workshops/sponsorships | $1k–$5k | $5k–$15k | Start with revenue share/workshops before large media buys |
| Legal: name and open-source licensing | $3k–$10k | $8k–$20k | Includes clearance scope chosen with counsel, not a legal-cost guarantee |
| Security/privacy release review | $3k–$10k | $10k–$30k | Threat model, dependency/secrets review, external testing as appropriate |
| Tools, email, analytics, events | $1k–$3k | $2k–$6k | Avoid a large martech stack |
| Paid message tests | $0–$3k | $3k–$10k | No broad paid scale before retention |
| **Total excluding founder/product labour** | **$11k–$41k** | **$46k–$131k** | Stage spend; do not commit the full envelope on day one |

A credible open-source programme also needs roughly **0.5–1.0 maintainer/DevRel FTE** across triage, review, releases, documentation, and community once public activity grows, plus security-sensitive engineering review. If that capacity is unavailable, release a smaller surface rather than opening every component with poor support.

### First spend priorities

1. participant research and accessibility;
2. brand/licensing counsel;
3. security and release readiness;
4. excellent demos, documentation, and evidence;
5. practitioner partnerships;
6. paid acquisition last.

---

## 13. Should Butler be open source?

### 13.1 Recommendation

**Yes—open source the local product using Apache-2.0, after name clearance and a security/licence readiness gate.** Open the macOS app/core, Chrome extension, VS Code extension, bridge, schemas, tool contracts, fixtures, and evaluation harness. Keep signing secrets, private vulnerability reports, user data, credentials, and any future managed control plane out of the public repository.

Call the model **“open local core / commercial team platform.”** The strategic prize is to make Butler’s contracts and approval model a public standard with the best conformance suite and reference implementation. The open personal product should remain fully useful offline for one user, without an account, licence key, or paid service (apart from any model/provider the user chooses).

Do not create an artificial proprietary boundary in today’s local product merely to make open core look viable. If managed team/enterprise services later exist, they can be separately licensed without removing local privacy, consent, approval, or export capabilities from the open product.

**Why Apache-2.0 over MIT:** both support broad adoption and proprietary derivatives; Apache-2.0 adds an explicit contributor patent grant and patent-retaliation provision, as shown in the [OSI-approved licence text](https://opensource.org/license/apache-2-0). It also states that the licence does not grant rights to the licensor’s trademarks. That combination fits developer and enterprise adoption, provided counsel agrees.

**What not to do:** use a Business Source License, Sustainable Use License, Commons Clause, or another field-of-use restriction while advertising Butler as “open source.” Those may be valid business choices, but they are source-available strategies and should be described accurately.

### 13.2 Benefits

| Benefit | Why it matters to Butler | Condition for realising it |
|---|---|---|
| Inspectable trust | Users can verify capture, consent, permissions, learning, and approval boundaries | Readable architecture, reproducible builds/tests, and no misleading telemetry |
| Developer adoption | Lowers evaluation friction for maintainers and privacy-conscious teams | Working binary, excellent quickstart, useful first run, responsive maintainers |
| Faster PMF learning | Public issues and fixtures expose real environments and failure modes | Structured issue templates and privacy-safe reproduction process |
| Connector ecosystem | Typed contracts let others add integrations | Stable versioned interfaces, security review, conformance tests, clear roadmap |
| Security feedback | More people can inspect threat boundaries and report flaws | Private disclosure, coordinated fixes, signed releases, security ownership |
| Credibility with local-first buyers | The local-control promise can be examined rather than trusted on copy alone | Data-flow documentation must match implementation |
| Recruiting and partnerships | Contributors and integrators can evaluate the team’s engineering quality | Consistent governance and respectful review |
| Defence against clones | Official community, trust record, and ecosystem can compound faster than secret UI code | Continue shipping and supporting users; code visibility alone is not a moat |

### 13.3 Costs and risks

| Cost / risk | Practical consequence | Mitigation |
|---|---|---|
| Maintenance and support | Triage, docs, reviews, release management, and community moderation consume engineering time | Budget 0.5–1.0 FTE as activity grows; keep scope narrow; publish response expectations |
| Competitors can reuse code | A permissive licence allows proprietary derivatives and hosted competitors | Compete on trust, evals, ecosystem, distribution, and release velocity; protect the official brand and signing identity |
| Security exposure | Attackers can inspect the bridge, permissions, and execution paths | Threat model, security review, secret scanning, private disclosure, least privilege; remember secrecy was not a security boundary |
| Community expectations | Users may expect platforms/connectors outside the milestone | Publish scope and non-goals; use an RFC process; do not let feature votes override safety |
| Licence/dependency compliance | Mixed Swift, TypeScript, assets, schemas, and dependencies need clean provenance | Dependency inventory/SBOM, licence checks, NOTICE where needed, asset licences, counsel review |
| Contribution rights | Unclear inbound terms can complicate future distribution | Default to inbound=outbound Apache-2.0 with a Developer Certificate of Origin; use a CLA only if counsel identifies a real need |
| Brand confusion and hostile forks | Forks may present themselves as official or weaken release trust | Trademark policy, named official distributions, signed/notarised releases, verified update channels |
| Monetisation tension | Users may resist later paid features or licence changes | State the commercial model early; keep future proprietary services separate; never reclassify safety features as paid |
| Public security reports/user data | Reproduction cases could leak paths, notes, tokens, or client information | Redaction templates, sanitised fixtures, maintainer review, private security intake, no credentials in issues |
| Superficial community | A launch can generate stars without retained users or contributors | Measure retained activated cohorts and repeat contributions, not vanity totals |

Open source also has an **opportunity cost**: the same maintainer hours could improve the core handoff. Open a small, reliable, well-documented vertical rather than an ambitious but unsupported monorepo.

### 13.4 Licence options considered

| Option | Adoption potential | Reciprocity / protection | Business implication | Fit |
|---|---|---|---|---|
| MIT | Very high; extremely simple | No explicit patent grant; derivatives may be closed | Easy adoption and cloning | Good, but Apache-2.0 is preferable for explicit patent language |
| **Apache-2.0** | **Very high, including enterprise** | **Permissive; explicit patent grant/retaliation; derivatives may be closed** | **Future paid services remain possible; official trademark separate** | **Recommended** |
| GPLv3 | Lower for some proprietary/enterprise integrations | Distributed derivatives carry copyleft obligations | Discourages closed forks but narrows usage | Consider only if share-alike is a core mission |
| AGPLv3 | Lower for some SaaS and enterprise users | Network use can trigger corresponding-source obligations for modified covered programs | Stronger against closed hosted derivatives, but greater adoption/legal friction | Possible for a server, less aligned with maximum client penetration |
| Open core (Apache-2.0 + separate proprietary modules) | High if the open product remains genuinely useful | Open local core, closed managed services | Clear team/enterprise monetisation | Recommended future structure, not an excuse to cripple the local product |
| BUSL / Sustainable Use / source-available | Potentially lower community and ecosystem adoption | Restricts specified uses; not OSI open source | More protection against some competitors | Do not choose if the goal is maximum developer goodwill and open-source distribution |

Licence choice is a legal and business decision; obtain qualified advice before publication, especially given the existing uses of the Butler name.

### 13.5 What comparable products teach us

| Product/model | Verified current pattern | Lesson for Butler |
|---|---|---|
| [PostHog](https://github.com/PostHog/posthog/blob/master/LICENSE) | MIT outside `ee/` and third-party components, with separately licensed enterprise code and hosted monetisation | PostHog credits open source with trust, feedback, hiring, and early adoption, but its own [benefits/costs review](https://posthog.com/newsletter/open-source-benefits) also describes monetisation difficulty, support burden, and competing with the free product |
| [Supabase](https://supabase.com/docs/guides/getting-started/architecture) | Apache-2.0 Studio and other components alongside MIT/PostgreSQL-licensed projects; paid managed operations | Portability and open standards can drive adoption, but they force the company to compete on UX and operations rather than lock-in |
| [n8n](https://docs.n8n.io/n8n-community-license/community-license/) | Sustainable Use License plus Enterprise License; n8n explicitly calls this source-available fair-code, not open source | Commercial-use restrictions may protect embedding revenue, but they sacrifice the open-source claim and add procurement/contribution friction |
| [Raycast](https://www.raycast.com/faq) | Closed native app with reviewed open-source Store extensions and Script Commands | A closed core can build a large ecosystem; for Butler, closing approval, encryption, and capture code would give up a central trust differentiator |
| [Cal.com / Cal.diy](https://cal.com/blog/cal-diy-open-source-to-closed-source) | In 2026 Cal.com separated its commercial product from MIT-licensed Cal.diy, moving team/workflow/enterprise functions out of the open product | Late splits create CI, security-backporting, maintainer, and community-trust costs. Set Butler’s open/commercial boundary before adoption |

The common lesson is that **open source is a distribution and trust strategy, not a business model**. Butler still needs a clear reason to pay: organisational coordination, managed operations, and support—not artificial restrictions on personal privacy or safety.

### 13.6 What should remain proprietary or private

Keep these concepts distinct:

- **Open by default:** application/client code, bridge, contracts, rule/planner implementation, connector SDK, test/eval harness, documentation, and sanitised fixtures.
- **Potentially commercial later:** hosted team administration, SSO/SCIM, organisation policy management, managed audit retention/export, certified enterprise connectors, managed deployment/support, and explicitly authorised team-routine sharing.
- **Always private:** user workflow history, source content, credentials, signing keys, notarisation credentials, production analytics, vulnerability reports before coordinated disclosure, and customer information.
- **Never paywalled:** learning consent, kill switch, local deletion, approval before writes, security fixes, basic auditability, and the ability to export one’s own routines/data.

Open-source code does not mean third-party models are open, inference is free, or external connectors are local. Say exactly what is open and what still depends on external services.

### 13.7 Open-source launch checklist

**Legal and brand**

- [ ] Complete name/trademark/discoverability review and decide the public name.
- [ ] Complete founder/employee IP assignments and confirm that the operating entity may publish every intended component.
- [ ] Add Apache-2.0 `LICENSE`, copyright/NOTICE handling, asset licences, and SPDX conventions as appropriate.
- [ ] Inventory dependencies and generate an SBOM; resolve incompatible or unclear licences.
- [ ] Add a trademark policy distinguishing official releases from forks.
- [ ] Choose DCO/inbound contribution terms and document them.

**Security and privacy**

- [ ] Run secret scanning across current files and history; rotate anything exposed.
- [ ] Publish a threat model covering Chrome Native Messaging, Unix socket IPC, tool execution, model providers, credentials, and updates.
- [ ] Add `SECURITY.md`, private reporting, response targets, and coordinated-disclosure process.
- [ ] Verify no user data, tokens, raw paths, private fixtures, or signing material enters the repo or CI logs.
- [ ] Keep release signing/notarisation in controlled CI, prevent untrusted fork workflows from accessing secrets, and verify update-chain integrity.
- [ ] Link official binaries to source revisions with checksums/provenance and prepare emergency rollback/revocation procedures.
- [ ] Run safety/privacy tests and external review proportionate to the release.

**Developer and community experience**

- [ ] Provide a five-minute quickstart and a signed release or reproducible build.
- [ ] Prove that a clean clone builds and runs the personal product without a Butler account or commercial licence.
- [ ] Add architecture, data-flow, permission, and “what Butler does not do” documentation.
- [ ] Add issue/PR templates, reproduction/redaction guidance, code of conduct, contributing guide, CODEOWNERS, and roadmap.
- [ ] Mark small, genuinely scoped good first issues and connector/eval tasks.
- [ ] Require appropriate review for bridge, permissions, tools, credentials, and update code.
- [ ] Publish support hours/expectations and a release cadence the team can sustain.
- [ ] Prepare the public benchmark, limitations, and a place to report wrong suggestions safely.

**Commercial clarity**

- [ ] Publish a short statement: local product is open; future paid team/managed services fund development; core privacy and safety are not upsells.
- [ ] Keep commercial modules separate rather than planning a future licence rug-pull.
- [ ] Define official distribution and support offerings before competitors define them for the community.

---

## 14. Principal risks and decision rules

| Risk | Early signal | Decision rule |
|---|---|---|
| Brand/search collision | Users confuse products; poor branded search; counsel identifies conflict | Resolve before major launch; do not spend to overcome an avoidable naming problem |
| Differentiation is only a feature checklist | Prospects respond “Notion/Go/Copilot already does that” | Return to a specific mixed-tool, local-control handoff and prove lower supervision; stop generic assistant campaigns |
| Suggestions are not missed | Low independent reuse after initial novelty | Do not scale; narrow or stop the wedge |
| Privacy promise exceeds implementation | Prospects ask about model data and the answer is unclear | Publish exact data flows; fix copy/product before further outreach |
| Open source consumes product time | Issue response slips and core milestones stall | Reduce public surface, pause acquisition, and fund maintainer capacity |
| EA service burden hides weak self-serve value | Every team needs bespoke setup and founder rescue | Treat as services revenue or redesign; do not call it scalable PMF |
| Influencer reach produces tourists | High clicks, low activation/week-four retention | Stop the placement; score partners on retained cohorts |
| Community becomes an autonomy feature queue | Demand shifts toward broad monitoring and auto-actions | Restate scope and safety non-goals; do not let launch pressure change authority boundaries |
| Mac-only limits market | Strong interest from unsupported platforms | Track as future demand; do not promise dates or dilute the first reliable release |
| Metrics violate product principles | Marketing asks for content, paths, keystrokes, or session replay | Use consented aggregate/path-free metrics and qualitative review; reject the instrumentation |

---

## 15. The next ten business days

1. **Name:** commission the clearance/discoverability review; pause major brand spend until decided.
2. **Positioning:** replace broad assistant copy with the verifiable-handoff message and separate segment pages.
3. **Interviews:** book 15 developers and 15 EAs using the disqualifiers in §4.
4. **Baselines:** package the related-test comparison and sanitised meeting-to-project benchmark.
5. **Trust:** draft the model/provider-specific data-flow diagram and Executive Workflow Trust Brief.
6. **Proof:** capture the two short demos with release-status labels and no unsupported time-saving claims.
7. **Recruitment:** select two developer maintainers and two EA educators for critique, not promotion.
8. **Measurement:** implement the segmented activation/retention/safety dashboard with path-free events.
9. **OSS:** run brand, licence, dependency, history-secret, and threat-model checks; estimate ongoing maintainer capacity.
10. **Decision meeting:** at day 10, choose whether each wedge advances, narrows, or stops based on repeated pain and observed baseline advantage.

The growth mandate is simple: **earn the first useful handoff, make it repeatable, make it inspectable, then let the right communities carry it.**

---

## Appendix A. Internal product sources

- [Product thesis: Your work, one step ahead](processed/butler-your-work-one-step-ahead.md)
- [Current product positioning and competitive cautions](../analysis/positioning.md)
- [MVP goals and pilot questions](../analysis/mvp-product-goals.md)
- [macOS companion and meeting-note vertical PRD](../plans/macos/PRD.md)
- [Chrome MV3 capture/review PRD](../core/chrome/PRD.md)
- [Evaluation metrics and safety tests](../plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md)
- [Roadmap and release status](../plans/ROADMAP.md)

## Appendix B. External research notes

External product and community references were reviewed on **2026-12-02**. Competitor capabilities, influencer roles, community rules, audience sizes, and sponsorship offerings change; revalidate them before each campaign. No external party named in this guide has been represented as a partner, endorser, or committed channel.

The most decision-relevant external sources are:

1. [Superhuman Go — proactive agents across work surfaces](https://superhuman.com/go)
2. [Notion — AI Meeting Notes triggering Custom Agents](https://www.notion.com/releases/2026-07-31)
3. [Cursor — reducing suggestions while improving acceptance](https://cursor.com/blog/tab-rl)
4. [Microsoft HAX — time proactive services based on context](https://www.microsoft.com/en-us/haxtoolkit/guideline/time-services-based-on-context)
5. [Hello Butler — existing AI assistant using the Butler name](https://hellobutler.app)
6. [Hexpy Butler — existing local open-source agent using the Butler name](https://github.com/Hexpy-Games/butler)
7. [OSI — Apache License 2.0](https://opensource.org/license/apache-2-0)
8. [OSI — overview of releasing open-source software and licence families](https://opensource.org/education/releasing-open-source-software)
