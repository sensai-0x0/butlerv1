---
title: "Butler Inline Suggestions Without Breaking Flow"
source: "../Butler Inline Suggestions Without Breaking Flow.pdf"
---

- Butler: Inline Suggestions Without Breaking 

# Flow 

- Research and prototype brief for Shaivra · 21 November 2026 

# The decision 

- Prototype  one passive cue at a meaningful workflow moment, with a short preview that opens** 

- **only on request** **. Start in the IDE with a read-only action: finding the relevant test file after a developer saves a source file. Compare a quiet gutter marker with a labeled inline cue and a pull-only baseline. Keep the discovery and execution logic identical so the test measures the cue, not the quality of different recommendations. 

- The core design distinction is  “there’s something here” versus “here’s what would happen.”** ** Borrow Grammarly’s split between a mark at the relevant location and a separate review surface. Borrow Cursor’s ability to make the next action concrete and easy to ignore, not its right to occupy the caret or the Tab key. Grammarly’s own 2026 Superhuman Go release expands this pattern to proactive 

- agents and next steps, so “Grammarly for workflows” is a useful UX analogy, not a defensible point of 

- differentiation on its own (~[Grammarly browser guide]()~, ~[Cursor Tab documentation]()~, ~[Superhuman Go 1.0] 

- ()~). Butler’s first testable advantage should be whether it can use project context to offer the right 

- engineering next step, explain why, and stay quiet the rest of the time. 

- What Grammarly and Cursor actually do 

>  Product pattern** **  Documented interaction** **  What transfers to Butler** ** Grammarly browser Some items are underlined in Use two ways in: a local cue extension the text. Hovering the for the active context and a underline opens a named place to review or suggestion card. The widget recover suggestions. Don’t shows a suggestion count make hover the only entry. and opens another review path; presentation varies by subscription (~[browser <u>extension guide]()~).</u> 

|Grammarly Editor and<br>desktop|In the Editor, clicking a card<br>locates the associated<br>phrase; cards support<br>Accept, Dismiss, and Learn<br>more. The desktop app also<br>supports clicking the<br>underlined text or its widget<br>(~[<br>Editor guide<br>]()~,~[<br>desktop guide<br>]<br>()~).|Keep the code anchor and<br>review item linked. Separate<br>closing a preview, dismissing<br>a recommendation, and<br>changing a standing<br>preference.|
|---|---|---|
|Superhuman Go and Inline<br>Intelligence|The Grammarly agent in the<br>Go extension uses underlines<br>and a sidebar list. In the<br>Chrome Inline Intelligence<br>flow, selecting editable text<br>reveals an icon; activating it<br>opens a menu, and a rewrite<br>card allows comparison with<br>the original before applying<br>(~[<br>Go browser guide<br>]()~,~[<br>Inline<br>Intelligence guide<br>]()~).|Passive detection and user-<br>initiated help are separate<br>entry points. Offer an<br>explicit Butler: Inspect<br>Selection command later;<br>don’t assume that selecting<br>text is consent to open a<br>menu, send context, or act.|
|Cursor Tab|Grayed-out code is a<br>preview distinct from<br>committed code; Tab<br>accepts it, Escape or<br>continued typing rejects it,<br>and partial acceptance is<br>available. It also predicts<br>multi-line edits and<br>navigation, including a<br>separate portal for jumps to<br>another file. Snooze and per-<br>file-type disable exist(~[<br>Tab<br>documentation<br>]()~,~[<br>Fusion<br>announcement<br>]()~).|Show the smallest useful<br>next action. A read-only<br>navigation suggestion can<br>name its destination; a future<br>edit should show a diff. Don’t<br>use ghost text to convey<br>optional information or<br>compete for Tab.|



|Cursor selected-code actions<br>and review|Cursor IDE 3.28, dated 3<br>November 2026, retired the<br>old Cmd+K inline-edit<br>prompt; Cmd+K now sends<br>the selection to Agent. The<br>same release notes<br>document screen-reader<br>support for Tab suggestions<br>and keyboard-accessible<br>inline-diff Keep and Undo<br>controls. Cursor describes<br>Agent edits as being applied<br>as it works, with unwanted<br>changes rejected during<br>review(~[<br>Cursor IDE 3.28<br>release notes<br>]()~,~[<br>Agent<br>documentation<br>]()~).|Treat the old inline prompt<br>as a historical reference, not<br>the current product. Copy<br>scope visibility and<br>accessible review controls,<br>not Agent’s apply-then-<br>review default for Butler’s<br>first mutating workflow.|
|---|---|---|
|Native IDE cues|VS Code shows a light bulb<br>when relevant Code Actions<br>exist, and uses squiggles for<br>diagnostics; actions can be<br>opened without the mouse.<br>IntelliJ distinguishes<br>intention actions from<br>problems and can show a<br>preview or description(~[<br>VS<br>Code Code Actions<br>]()~,~[<br>IntelliJ<br>intention actions<br>]()~).|A gutter location fits IDE<br>conventions, but a red<br>squiggle or lookalike light<br>bulb would imply “fix this.”<br>Use a distinct shape plus a<br>named, keyboard-operable<br>entry.|



# What the evidence does and does not say 

-  Fewer can be better:** ** Cursor reports that one Tab model made 21% fewer suggestions with a 28% higher acceptance rate on the suggestions it showed compared with its previous model. Its 25% acceptance threshold is an illustrative reward example, not a launch target for Butler; the result compares models and does not establish that a particular visual cue improved productivity 

- <u>(</u> ~[Cursor’s online RL write-up ]()~). 

-  Timing is part of UX:** ** Microsoft’s human–AI guidelines favor context-sensitive timing, efficient 

- invocation and dismissal, and limiting the service when uncertain. Iqbal and Bailey studied deferring notifications to task breakpoints in programming and diagram editing; that supports testing timing around work transitions, not assuming every save is a good moment (~[Microsoft 

- <u>Research human–AI interaction guidelines]()~, ~[Iqbal and Bailey, CHI 2008]()~).</u> 

-  Explanations can persuade without helping:** ** In three task datasets studied by Bansal and colleagues, explanations increased acceptance of AI recommendations whether or not they were correct, without improving the complementary performance gains. Give users checkable evidence and a destination or diff, not a persuasive “AI thinks this will help” justification ( ~[Bansal <u>et al., CHI 2021]()~).</u> 

>  Disclosure is for optional detail:** ** Nielsen Norman Group’s guidance differentiates contextual 

   - help from pushed interruptions and warns against hiding essential information in info tips. A tooltip is for supplemental text; an activated popover with buttons or links is a different component (~[NN/g on contextual help ]()~, ~[NN/g on info tips ]()~, ~[Carbon on toggletips ]()~). 

- ⠀These sources establish documented behavior and design principles. They do not tell us which treatment Butler’s users will notice, how many false positives they will tolerate, or how Cursor and Grammarly performed in private interface experiments. The rankings and thresholds below are prototype decisions, not measured outcomes. 

- Choose the indicator by what it promises 

|Technique****|Best use****|Risk or failure**<br>**mode****|Butler call**<br>**|
|---|---|---|---|
|Neutral gutter**|A recommendation|Competes with|Test first.****Use as a|
|**marker****|belongs to a line or<br>symbol, but is|breakpoints, Git<br>change bars, and|range or line cue<br>with Butler (1) and a|
||optional.|diagnostic UI; a<br>mark alone is not a|keyboard command<br>as the action path.|
|||reliable button.|Suppress it when<br>the anchor overlaps<br>a diagnostic in the<br>prototype.|





<!-- Start of picture text -->
** Labeled inline  A suggestion is  Adds visible weight  ** Test against the<br>cue / CodeLens ** attached to a  and can shift the  gutter. ** Butler:<br>symbol and should  editor’s vertical  Related test opens<br>be understood on  layout; can  the same preview.<br>first encounter. disappear when  Only one cue for the<br>CodeLens is  active context.<br>disabled.<br>** Dotted underline ** The detail genuinely  Can look like a link,  ** Reserve for prose **,<br>belongs to a word,  spellcheck, or lint.  e.g., a PR<br>claim, or exact  Decorative  description or a<br>phrase. underlines don’t  workflow note. Pair<br>communicate an  with a named<br>accessible action by  Context or Evidence<br>themselves. control.<br>** Soft background  Temporarily  Permanent fills can  ** Use for active<br>highlight ** confirms which span  be confused with  preview only. ** Don’t<br>an already-open  selection, search  paint every<br>item refers to. matches, or a diff.  opportunity in a file.<br>Large highlights<br>don’t say what to do<br>next.<br><!-- End of picture text -->



<!-- Start of picture text -->
don’t say what to do<br>next.<br>** Tooltip or  Tooltip for a short,  Hover-only cards fail  ** Use an activated<br>interactive popover  ** read-only hint.  on touch; transient  card in surfaces<br>Popover when the  cards can obscure  Butler owns. ** In the<br>user needs to  the anchor or vanish  stock IDE prototype,<br>inspect detail or use  on the way to their  use native Quick<br>controls while  controls. Pick or a companion<br>staying near the  view; don’t require a<br>source. pixel-perfect<br>anchored card.<br><!-- End of picture text -->



<!-- Start of picture text -->
** Status count /  The suggestion  Easy to miss on its  ** Keep one named<br>review list ** spans a file, task, or  own; a count that  route in all variants. **<br>workflow, or the  changes constantly  Treat status-only as<br>origin is offscreen. becomes peripheral  the baseline.<br>noise. Document whether<br>the count is for the<br>active file rather<br>than the workspace.<br>** Selection action ** User wants an  Can hijack ordinary  Add later as an<br>explanation or other  selection, copying,  explicit command,<br>help on a precise  or drag gestures. not as a pop-up on<br>range. every selection.<br>** Ghost text / diff ** Ghost text conveys  Ghost text looks like  ** Skip ghost text. **<br>an exact insertion; a  autocomplete. A  Use a diff only when<br>diff conveys a  patch hides  Butler proposes to<br>proposed change to  consequences when  modify something;<br>existing material. destinations,  show scope, and<br>operations, or  leave Apply<br>affected files aren’t  separate.<br>shown.<br><!-- End of picture text -->

Two adjacent examples sharpen the difference between information and action. Hypothesis lets readers click highlights or open a sidebar to find an annotation; the highlight is an address, not a command. GitHub’s action is labeled Commit suggestion because applying a PR suggestion actually creates a commit. Butler’s labels should likewise distinguish View context, Open test file, Preview changes, and Apply changes ( ~[Hypothesis annotation basics]()~, ~[GitHub suggested changes ]()~). 

Prototype handoff 

# First workflow: find the related test 

On an eligible save in a fixture repository, Butler finds one matching test using a deterministic workspace rule. For example, a local fixture maps calculateTotal in src/checkout/totals.ts to tests/ checkout/totals.test.ts; Butler shows the gutter or CodeLens cue at the symbol only if the edited range matches that symbol. If the evidence only supports a file-level match, keep the suggestion in 

- the status entry rather than pointing to an arbitrary line. Verify the destination exists, store the reason 

- and document version, and surface at most one cue. A passive cue does not open a preview, steal 

- focus, run tests, or modify the editor. 



<!-- Start of picture text -->
** State ** ** What the developer sees ** ** What happens **<br>** Available ** A gutter mark or Butler: Related  Continue editing normally.<br>test, plus a file-scoped Butler (1)  Activation is available from the<br>entry. In the pull-only variant,  status item or Butler: Show<br>only the common entry remains. Suggestions; CodeLens also<br>opens it in its own variant.<br>** Preview open ** ** Open related test ** · tests/ Opening the preview does not<br>checkout/totals.test.ts · ** Why  open the test. In native Quick<br>here? ** “This workspace maps  Pick, use explicit action items<br>calculateTotal to this test file.” ·  with a reason/path summary;<br>** Open test file ** / ** Dismiss  keep Open test file a separate<br>suggestion **. choice. After navigation,<br>preserve the normal editor<br>history so the user can return.<br>** Closed or dismissed ** Escape closes the preview and  Close or ignore is not negative<br>makes the same item  preference feedback. Provide<br>recoverable. Dismiss suggestion  Pause Butler separately before<br>removes this instance. any persistent personalization.<br>** Expired  ** If the file, anchor, workspace, or  Validate the active document<br>target changes and the item no  and destination before acting.<br>longer checks out, the cue  No silent retargeting or<br>disappears. If already open, say  replacement of a preview the<br>“This suggestion no longer  user is reading.<br>matches” and disable the action.<br><!-- End of picture text -->

- Where to build it 

      - ** Use an editor decoration for the passive mark, CodeLens for the 

   -  Start native in VS Code.** 

   - labeled variant, a single file-scoped status item and Command Palette entry for both, and native 

   - Quick Pick for the preview. Don’t plan on a custom click handler for a decoration. Use a native 

side view if a richer review surface becomes necessary, and smoke-test the extension behavior separately in Cursor before claiming compatibility (~[VS Code extension guides]()~, ~[VS Code API <u>reference]()~, ~[status bar guidelines]()~, ~[webview guidelines]()~).</u> 

 Keep render markers separate from document content.** ** Don’t inject persistent markup into code. Grammarly’s engineering team documented compatibility issues from inserting wrapper nodes and performance costs from keeping overlay geometry aligned. In a web editor Butler owns, use that editor’s native view decorations or a visual range highlight with a separate accessible trigger. Store positions against a document version; for persistent prose anchors, add local context to disambiguate repeating text, and fail closed when ambiguous ( ~[Grammarly on <u>underlines</u> ]()~, ~[CSS Custom Highlight API ]()~, ~[W3C Web Annotation Data Model]()~). 

 Avoid flicker and input overhead.** ** Keep the first detection off the keystroke path. Recalculate after eligible saves, collapse duplicate suggestions, don’t show while typing or composing text, and drop delayed results once the user has changed context. Profile on a large file and compare to the same editor without the extension. Grammarly’s own input-lag case study shows why underline rendering and overlap checks need their own performance budget ( ~[Grammarly input- <u>lag case study]()~).</u> 

 Make access independent of the mark.** ** Provide visible focus, meaningful labels, predictable keyboard order, and a no-pointer path. Escape should return focus to the initiating control or restore the editor’s caret when opened by command. For a custom web card, test zoom, reflow, edges, touch, and screen readers; if hover/focus reveals supplemental author-controlled content, follow WCAG 1.4.13’s conditions. Use non-color signals and sufficiently sized controls; WCAG 2.5.8 generally requires at least 24 × 24 CSS px for web pointer targets, subject to its exceptions <u>(</u> ~[WCAG 2.2]()~, ~[WCAG hover or focus]()~, ~[WCAG target size]()~, ~[VS Code accessibility]()~). 

## ⠀What not to build for this test 

No floating assistant widget across apps, model training, keystroke capture, voice, automatic execution, multi-step routines, notification toasts, or broad telemetry. The first pass tests whether the UI can make one independently verifiable next step easier to find. Add a second workflow only when the first cue demonstrates value. For a future multistep workflow, fit the first card to a summary and a Preview workflow action; put steps, destinations, permissions and effects in the preview before separate approval. 

# Validation that can change the decision 

Recruit  eight IDE users** ** for a short moderated test, including experienced Cursor and VS Code users, keyboard-heavy users, and, where feasible, assistive-technology users. Use matched fixture tasks and counterbalance variant order. Give participants an engineering goal, not a cue-finding instruction, and 

- allow normal search or navigation as alternatives. Include a task where no suggestion should appear and another where a once-valid candidate expires. Hold the preview, candidate quality, eligible timing, and destinations constant across variants. Run separate screen reader and keyboard end-toend QA even if the formative sample can’t represent all access needs. 

|Measure****|What to record**<br>**|Initial decision rule****|
|---|---|---|
|Unaided discovery and**<br>**meaning****|Did they find the relevant<br>help without a prompt?<br>Before opening, did they<br>think it meant “optional next<br>step,” “lint error,” or<br>“something already ran”?<br>Record time from first<br>eligible cue.|Aim for at least 6 of 8 to<br>discover and correctly<br>interpret the candidate<br>treatment. If the gutter is<br>missed or mistaken for a<br>diagnostic, prefer the label.|
|Useful outcome****|Time to open the correct test<br>and resume the task,<br>compared with the pull-only<br>baseline. Check accuracy, not<br>just how fast someone clicks.|Advance the proactive cue<br>only if it helps users reach<br>the correct test faster<br>without a consistent<br>interruption cost. With eight<br>participants, treat the<br>pattern as directional, not a<br>statistically established<br>effect.|
|Flow cost****|Extra clicks, unintended<br>openings, focus loss,<br>surprise, and reported<br>interruption. Watch users<br>during fast typing, scrolling,|An accidental action, broken<br>keyboard path, stale or<br>wrong-file open, or lost<br>editor focus on passive<br>display is a fix-before-pilot|
||and repeated saves.|defect.|



|Usefulness versus**|Local test events:|High open rate is not success|
|---|---|---|
|**engagement****|opportunity eligible, cue|if users don’t finish faster or|
||shown, preview opened,|are tricked into opening.|
||explicitly dismissed, acted|Don’t count no-click as|
||on, or expired; separate|rejection. Keep fixture IDs|
||keyboard and entry paths.|and categorical events only;|
||Count per eligible|omit raw code, file contents,|
||opportunity and per shown|filenames, and keystrokes.|
||cue.||



Start by building the command, fixture mapping, and shared preview; that is the working pull-only baseline. Add the gutter and CodeLens treatments behind a prototype switch, then run the test. If neither proactive cue improves the outcome, keep the pull-only workflow and try a more frequent or costly next step rather than making the interface louder. 

