---
title: "Butler - Architecture Guide"
source: "../Butler - Architecture Guide.pdf"
---

# Butler - Architecture Guide 

# Butler MVP architecture guide 

Build Butler as a local VS Code extension with  two workflows: Open related test and Open your usual next file.** ** Both use the same two-step interaction: reveal a suggestion, then choose whether to act on it. The first workflow makes Butler useful without any history; the second tests what makes Butler different from static editor shortcuts: whether it can recognize a repeated work pattern and offer it at the right moment. 

The VS Code prototype already passed a live keyboard smoke test for save, preview, Escape, opening a mapped test, and dismissal. Keep that interaction contract. The prototype used one fixture mapping and did not test a learned rule, screen-reader output, or Cursor compatibility. Everything marked [MVP] below is a build specification, not a claim that it has shipped. 

# The two interactions 

|Workflow** **|When Butler can**|What the preview**|What explicit**|
|---|---|---|---|
||**suggest it****|**shows****|**acceptance does**<br>**|
|[MVP]Open related**|A supported source|Open related test****·|Opens that existing|
|**test****|file is saved and|tests/checkout/|test in the editor.|
||exactly one test<br>matches a<br>supported<br>repository layout.<br>Works on first use.|totals.test.ts ·<br>“Matches this source<br>file by test naming<br>convention.”|Does not run it.|
|[MVP]Open your**<br>**usual next file****|Learning is enabled<br>and an eligible<br>source file is saved.|Open usual next**<br>**file** **· docs/release-<br>checklist.md · “After|Opens that existing<br>file in the editor.<br>Does not run a|
||One same-|saving this file, this|command or change|
||workspace|was your next file in|the file.|
||destination<br>dominates recent<br>observed transitions<br>from that source.|3 of 4 recent<br>observations.”||



# The shared two-step flow 

1.  Reveal:** ** Saving only makes the contextual Butler · 1 chip available. Activate it by click or keyboard, or use Butler: Show Suggestion from the Command Palette. Both routes call butler.showSuggestion and open one native Quick Pick. The suggestion remains file-scoped, so the chip belongs on the right side of the status bar ( ~[VS Code status bar guidance]()~). 

2.  Decide:** ** Enter on the named action opens exactly the displayed destination. ↓ then Enter on 

   -  Dismiss suggestion** ** suppresses that source version. Esc cancels the picker without dismissing the suggestion, changing the source, or teaching Butler a preference. Put the path in the item description and the reason in the item detail; neither requires hover ( ~[VS Code Quick Pick <u>guidance</u> ]()~). 

⠀ One candidate at a time.** ** If both workflows qualify, show the related test. If they point to the same file, show it once with the test reason. Do not reveal a second candidate immediately after a dismissal or open. Test the learned workflow on sources where it can actually appear; otherwise the pilot measures priority policy, not personalization. 

# System boundaries 

- [MVP]  Runtime:** ** One TypeScript extension in the desktop VS Code Extension Host. Begin with trusted, local workspaces and stable VS Code APIs. Support separated workspace-folder identities from the start and test multi-root explicitly. Disable the feature in Restricted Mode, remote sessions, web/virtual workspaces, and windows without a workspace. Use manifest capabilities plus runtime guards; workspace trust and virtual workspace support are distinct concerns ( ~[VS Code Workspace Trust guide]()~, ~[VS Code Virtual Workspaces guide]()~). 

- [MVP]  Authority:** ** The recommender proposes; a separate action runner is the only component allowed to open an editor. The MVP has one allowed effect, openExistingFile. No shell, task execution, file mutation, clipboard access, model calls, account, server, or background repository scan. A folder being trusted does not authorize arbitrary commands. 

- [MVP]  Surfaces:** ** One status-bar item, one command, and one picker. Settings can disable suggestions or opt into local learning; they are not extra steps in either workflow. Hold CodeLens, gutter markers, a review queue, and Inspect Selection out of this release. Neither workflow has evidence of a line-level relationship, so a line marker would imply precision Butler does not have. 

- [PROD]  Out of scope:** ** Multi-step execution, running targeted tests, PR or ticket actions, sharing code, cross-device profile sync, and cloud inference. Do not build the interfaces for these until 

the pilot demonstrates a need. 

⠀Components and ownership 



<!-- Start of picture text -->
text<br>VS Code events                           User activates chip or command<br>│ │<br>▼ ▼<br>Host adapter  ───▶  Controller / session state  ──────────▶<br>Quick Pick<br>│ │ ▲ │<br>│ ▼ │ ▼<br>│            Candidate policy                       Typed user choice<br>│ │ │ │ │<br>│ ▼ ▼ ▼ ▼<br>│         Related-test  Usual-next             Suppression      Action runner<br>│             rule         rule                                       │<br>│ ▲ ▼<br>└──▶  Opt-in learner  ─────── ┴── Local profile                   VS<br>Code editor<br>Both rules, the learner, and the action runner share the safe file resolver.<br>** Suggested module ** ** Owns ** ** Does not own **<br><!-- End of picture text -->

|extension.ts, host/events.ts|Activation, VS Code<br>subscriptions, save<br>classification, active editor<br>and configuration adapters,<br>disposal.|Rule logic or direct file<br>opening.|
|---|---|---|
|core/controller.ts, core/<br>policy.ts|One current snapshot and<br>candidate, generation<br>counter, expiry, priority,<br>suppression, and action<br>dispatch.|VS Code rendering or<br>filesystem traversal.|
|rules/relatedTest.ts, rules/<br>usualNext.ts|Deterministic candidate<br>construction with evidence.<br>Unit-testable with fake<br>filesystem and profile inputs.|Display, persistence writes,<br>or effects.|
|learning/sampler.ts,<br>learning/store.ts|Eligible post-save<br>transitions, bounded per-<br>root history, store validation,<br>pruning, and consent.|Inference from UI clicks or<br>raw source content.|
|host/safeFiles.ts, host/<br>actionRunner.ts|Same-root path validation,<br>existing-file checks, final<br>revalidation, and the single<br>editor-open effect.|Candidate generation or<br>ranking.|
|host/chip.ts, host/preview.ts|Chip visibility and label, one<br>native picker, typed<br>selection, and accessible<br>error feedback.|Ranking, learning, or<br>autonomous navigation.|



# Data contracts 

Keep the core testable without launching VS Code. Give it normalized paths and opaque keys. Let the host adapter keep actual editor and document references, and use an in-memory identity per open document so a reopened file cannot inherit a previous editor session’s token. 

ts 

## type SourceSnapshot = Readonly<{ 

rootKey: string;          // Same workspace folder, not just folder name documentKey: string;      // In-memory identity, not persisted sourcePath: string;       // Normalized path relative to root version: number;          // VS Code TextDocument.version generation: number;       // Invalidates outstanding async work savedAtMs: number; }>; 

## type Evidence = 

| { kind: 'related-test'; layout: 'mirrored' | 'adjacent' } | { kind: 'usual-next'; support: number; sampleSize: number }; 

## type Candidate = Readonly<{ 

id: string;              // Unique to this proposal; used for scoped cleanup source: SourceSnapshot; targetPath: string;      // Relative, validated again at acceptance evidence: Evidence; expiresAtMs: number; action: 'open-existing-file'; }>; 

type PreviewChoice = 'open' | 'dismiss' | 'cancel'; 

## type OpenResult = 'opened' | 'stale-context' | 'missing-target' 

| 'rejected-target' | 'open-failed'; 

# Event flow, state, and timing 

# Eligibility and save handling 

-  Classify the save separately from doing work:** ** In the will-save listener, set or replace a shortlived marker on the document object: reason, document version, and timestamp. Do not call waitUntil, read files, or persist anything there. Consume the marker once on the matching did- 

save event; require the same document and version, a clean active editor, a supported path, and an unexpired marker. If the events cannot be matched, skip instead of guessing. Save participants that change the version can produce a safe miss; test formatting-on-save for the pilot. Manual is a VS Code save class, not proof that a human pressed a shortcut; the API includes saves initiated by other operations in that class ( ~[VS Code save events and reasons]()~). 

 Ignore Auto Save as a trigger:** ** AfterDelay and FocusOut do not generate candidates or arm the learner. The command only reveals a current candidate; it does not silently run another evaluation. If there is none, say “No suggestion for this file” and, where relevant, “Save the source file to check.” 

 Bound the work:** ** On a qualifying save, capture the source snapshot and start one evaluation. Check the generation and active snapshot before publishing. Start with a 5-second maximum age for pairing save events, a 750 ms evaluation deadline, and a 2-minute expiry from publication. These are pilot defaults, not measured thresholds. The editor never waits for a recommendation in order to finish saving. 

 Do not repeat the same prompt:** ** Keep a per-document/version attempt and suppression record. A repeated save with no content change does not renew expiry, rearm the learner, or reshow an accepted or dismissed candidate. If the first evaluation yields nothing, a changed version can try again. Leaving the source clears the presentation; returning to that same version does not republish. This deliberately favors fewer interruptions over recall. VS Code’s document version increments on changes, including undo and redo (~[VS Code TextDocument API ]()~). 

### ⠀Presentation state 

|Current state****|Event****|Next state and effect****|
|---|---|---|
|idle|New eligible save|evaluating; take snapshot and<br>allocate generation.|
|evaluating|Current candidate found|available; show Butler · 1. Stale<br>result or no match returns to idle.|
|available|Chip or command activation|previewing; create one picker<br>bound to this candidate ID.<br>Repeated activation never stacks<br>a second picker.|



|previewing|Escape or picker hides without<br>acceptance|available if still current; otherwise<br>idle. No dismissal or learning<br>signal.|
|---|---|---|
|previewing|Dismiss|idle; hide chip and suppress this<br>source version.|
|previewing|Open|validating; lock acceptance, then<br>recheck and perform the one<br>allowed effect. Consume the<br>candidate; stale or failed actions<br>never open a substitute.|
|Any non-idle state|Source edits, editor switches,<br>candidate expires, workspace/<br>settings become ineligible|Invalidate the generation and<br>clear only the affected candidate<br>and picker. Old async work may<br>finish but cannot render or act.|



Maintain one controller per extension host and one preview session ID per picker. Distinguish the picker hiding because it accepted a row from the picker hiding without a choice. createQuickPick gives the host explicit accept, hide, and disposal hooks; centralize those in one owner and dispose exactly once ( ~[VS Code QuickPick API ]()~). 

# Final action validation 

1. Capture the selected candidate and latch acceptance before any await. Verify that the active source is still clean, the document identity/version and generation still match, and the candidate has not expired. Verify the window is focused before dispatching the open; cancel a stale action rather than refocusing it. 

2. Reject absolute paths, traversal segments, URIs supplied as paths, unsupported schemes, or a target resolving to the source. Resolve the canonical folder and file paths using the local host’s filesystem. Use a path-component-aware containment check, not a string prefix; verify the resolved file belongs to the same workspace folder, including when a nested workspace root exists. Reject paths resolving outside the root through links and anything that is not a regular file. 

3. After asynchronous validation, compare the snapshot again. If it still matches, call showTextDocument for the validated target with { preview: true }. VS Code honors the user’s preview editor preference, so the guarantee is that Butler opens the requested file, not that 

every user sees an italicized preview tab (~[VS Code TextDocumentShowOptions API ]()~). 

4. On a missing target after explicit acceptance, give one non-modal message: “Butler couldn’t open the file because it’s no longer available.” On a stale source, use “Suggestion expired because the active file changed” only if the user actually attempted to act. Do not toast on passive invalidation. The prototype safely stayed put when the target vanished but gave no explanation; this is a specific MVP improvement. 

⠀There is still a small race between the final filesystem check and VS Code opening a file; catch an open failure and never retry a different path. Scope cleanup by candidate ID so an older operation cannot erase a newer proposal. The open itself does not grant access to future actions. 

# Recommendation rules 

# Open related test: useful without history 

Start with .ts and .tsx files under src/, excluding declaration files and test files. For src/checkout/ totals.ts, the rule probes only tests/checkout/totals.test.ts and src/checkout/totals.test.ts; for .tsx, use .test.tsx. Use Uri.joinPath for workspace URI construction and keep canonical containment checks at the filesystem boundary ( ~[VS Code URI API ]()~). 

-  One valid hit:** ** Present that file with the naming-convention explanation. Do not say the test imports the source or covers a symbol; the rule does not inspect contents. 

-  Zero hits:** ** Abstain and allow the learned rule to compete if eligible. 

-  Two distinct valid hits:** ** Abstain from the test workflow rather than guessing. The learned rule may still qualify independently. Treat symlink aliases to the same canonical target as one hit. 

-  Unverified lookup:** ** If one probe is inconclusive because of an access or I/O error, abstain from the test workflow rather than treating that path as absent. 

⠀Do not recurse through the repository, parse test bodies, or try many fallback naming patterns. If the pilot shows repeated misses for a documented layout such as .spec.ts, add that layout with fixtures and a defined ambiguity policy rather than making the rule silently broader. 

# Open usual next file: the smallest useful profile 

This is an empirical frequency rule, not an LLM or general process-mining system. Start with the same eligible source set as the test workflow. Destination types can include existing text files appropriate to a coding flow, such as .ts, .tsx, .md, and .json; exclude hidden directories, known dependency/build folders, and sensitive filenames such as .env* and credential files. Deny paths outside the selected root and never inspect contents to decide eligibility. 

 Observation:** ** When learning is on, arm one 30-second window on an eligible save. Count at most the first transition to a different active text editor if it falls within that window: still focused, same root, supported destination, not Butler navigation. End the window on the first different editor transition even if it cannot be counted. Cancel on a source edit, a superseding save, window focus loss, timeout, or an accepted Butler Open action. Repeated saves of the same version do not create new samples. Other extensions can cause editor transitions too; describe the evidence as “observed,” not “manually chosen.” VS Code exposes editor and window-state events, not a universal cause for an editor switch ( ~[VS Code window API ]()~). 

-  Independent evidence:** ** Freeze and cancel the sample before dispatching a Butler open, and ignore any resulting editor event for learning even if it arrives before the open promise settles. Do not count opening the picker, cancelling it, dismissing it, viewing the chip, or accepting Butler’s suggested destination as positive or negative training data. Otherwise the recommender would learn from its own behavior. 

 Threshold:** ** For that source path within that workspace folder, consider the latest 10 eligible transitions from the last 14 days. Require at least 4 observations, at least 3 for the same destination across at least 2 calendar days, and a share of at least 75%. Example: 3 of 4 across two days qualifies; 3 of 5 does not. A unique winner must still pass file validation. If it is unavailable, abstain rather than substituting the runner-up. Thresholds are pilot defaults to validate, not calibrated probabilities. 

-  Profile size:** ** Keep up to 100 source buckets per root, newest activity first. Each bucket stores up to 10 records of { targetPath, day }, plus enough bucket metadata to prune it. Use local calendar days consistently, with the day stored when the event occurs. Purge expired records before evaluation and before writes. A deleted or renamed file should become unusable immediately on validation; do not infer that a similarly named path represents the same file. 

⠀The learned flow will be silent at first in a fresh workspace. Ship deterministic fixtures and a timeinjected seed helper for local tests and demos, but do not seed real user workspaces or present test history as user behavior. 

# Privacy, persistence, and controls 

-  Default off for learning:** ** Use a user-scoped opt-in that a repository setting cannot enable. Before opt-in, run only the related-test rule. Provide a separate butler.enabled kill switch; disabling Butler stops both workflows, cancels pending work, and hides UI. Turning off learning alone preserves the test workflow. 

-  Local and partitioned:** ** Persist the bounded learning profile in a versioned workspaceState key, partitioned by root identity within multi-root workspaces. Use serialized updates in the host, 

validate the schema on load, and fail closed to an empty profile for unknown or malformed data. workspaceState is state for the opened workspace, not a cross-workspace profile ( ~[VS Code <u>ExtensionContext API</u> ]()~). 

 Deletion semantics:** ** Turning off learning immediately invalidates the in-memory profile, cancels pending sample commits, and queues deletion of the current workspace’s stored profile after any already-started store write. Track a consent generation so older profiles from closed workspaces are ignored and removed when those workspaces next activate, even if the user has since opted back in. A missing consent marker invalidates the stored profile rather than silently restoring it. Keep this non-content marker in local installation state and do not sync it. Disk cleanup of a closed workspace is deferred until activation, and the retention window is enforced when the extension runs. Do not claim encryption or immediate deletion of files the extension cannot access. 

-  No collection service:** ** Do not read source text, keystrokes, terminal output, clipboard contents, credentials, or Git history. The local profile contains relative paths because the rule needs to identify a destination; those paths can still be sensitive. Never send them, add them to output logs, or export them as metrics. Keep dismissal and candidate state in memory. Pilot measurement should use consented observation or aggregated, path-free local counts, not a telemetry backend. 

### ⠀Build order and release checks 

Implementation sequence 

1.  Deliver the deterministic slice:** ** Split the starter into host adapter, controller, related-test rule, safe file validator, and native renderer. Implement real layout resolution and stale-target feedback. Preserve the fixture and re-run the live keyboard flow before starting learning work. 

2.  Add the learned slice:** ** Implement sampler, profile store, threshold, and opt-in control. Test with a fake clock and seeded histories before using real profiles. Confirm no learning writes before opt-in and no self-training after a Butler-driven open. 

3.  Package the pilot:** ** Bundle and pin the minimum VS Code version actually tested, ship a local .vsix, and keep one isolated fixture for each workflow, plus one with both eligible. Test the supported version and a current stable version. Cursor is a separate compatibility check, not part of the initial support claim. 

### ⠀Release gates 

|  Area** ** |  Required check** ** | 

|Area** **|Required check**<br>**|
|---|---|



|Trigger and relevance|Editing alone opens nothing; Auto Save opens nothing and adds no<br>sample. A supported explicit-class save shows one chip without<br>stealing focus. An unrelated file, ambiguous test match without<br>learned evidence, or weak history shows none.|
|---|---|
|Two-step keyboard flow|Command Palette and keyboard status-bar entry open the same<br>picker. Its display names one action, one target, and one reason.<br>Esc preserves the source and permits reopening before expiry;<br>dismiss suppresses the version; explicit Open navigates to exactly<br>the displayed file. VS Code documents keyboard workbench and<br>status-bar navigation in its ~[<br>accessibility guide<br>]()~.|
|Race and boundaries|Delayed generation N cannot overwrite N+1. Source edit, expiry,<br>folder change, or disable invalidates a pending open. A missing<br>target, a directory, a sibling-root path, and a symlink escaping the<br>root cannot open. Two accepts produce at most one open. An<br>invalid passive candidate never triggers a toast.|
|Learning and privacy|3/4 across two days qualifies; 3/5, same-day-only samples, and<br>expired history do not. Butler-driven navigation never trains.<br>Turning learning off drops old history; two roots do not share<br>observations; no path or code appears in metrics or logs.|
|Host and accessibility|Unit-test policy with injected clock/filesystem and run integration<br>tests in the Extension Development Host using a fixture. Then<br>manually test keyboard-only, high contrast, and at least one real<br>screen reader. Capture what is announced for the chip, target,<br>reason, dismissal, and error. Editor-host tests and screen-reader<br>checks are separate gates( ~[<br>VS Code extension testing<br>]()~,~[<br>VS Code<br>accessibility<br>]()~).|



# What the pilot must answer 

 Does Butler save a navigation step?** ** Compare seeded, counterbalanced tasks with normal VS 

Code navigation. Measure time to the correct target and mistaken opens, not just preview opens. Record unaided chip discovery separately from completion once the command is known. 

 Does the profile add value?** ** First collect path-free counts of eligible saves, candidates selected by each rule, previews, opens, dismissals, and stale attempts. Then review a small set of real learned suggestions with opted-in pilot users: would they have gone there next without Butler? Use separate denominators for eligible opportunities and shown suggestions. Check cold-start coverage and how often the test rule masks the learned rule before treating low usage as a relevance failure. 

 Does the experience stay quiet?** ** Start with engineering goals of a p95 below 250 ms from didsave to chip on supported local fixtures and below 150 ms from activation to visible picker for a ready candidate. Measure those rather than promising them. Hold the pilot for any unsolicited popup, incorrect-destination open, cross-root escape, or profile write before opt-in. 

⠀The MVP is done when both workflows are useful through the same two-step contract, and when Butler can explain why it suggested a file without observing or doing more than it needs to. 

