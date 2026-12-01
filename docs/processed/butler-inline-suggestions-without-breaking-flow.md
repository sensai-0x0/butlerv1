---
title: "Butler Inline Suggestions Without Breaking Flow"
source: "../Butler  Inline Suggestions Without Breaking Flow.pdf"
---

# Butler: Inline Suggestions Without Breaking Flow 

Research and prototype brief for Shaivra · 21 November 2026 

## The decision 

Prototype one passive cue at a meaningful workflow moment, with a short preview that opens only on request. Start in the IDE with a read-only action: finding the relevant test file a�er a developer saves a source file. Compare a quiet gutter marker with a labeled inline cue and a pull-only baseline. Keep the discovery and execution logic identical so the test measures the cue, not the quality of different recommendations. 

The core design distinction is “thereʼs something here” versus “hereʼs what would happen.” Borrow Grammarlyʼs split between a mark at the relevant location and a separate review surface. Borrow Cursorʼs ability to make the next action concrete and easy to ignore, not its right to occupy the caret or the Tab key. Grammarlyʼs own 2026 Superhuman Go release expands this pattern to proactive agents and next steps, so “Grammarly for workflows” is a useful UX analogy, not a defensible point of differentiation on its own (Grammarly browser guide, <u>Cursor Tab documentation, Superhuman Go 1.0). Butlerʼs first testable advantage should be whether</u> it can use project context to offer the right engineering next step, explain why, and stay quiet the rest of the time. 

## What Grammarly and Cursor actually do 

|Product pattern|Documented interaction|What transfers to Butler|
|---|---|---|
|Grammarly<br>browser<br>extension|Some items are underlined in the text.Hovering the underline<br>opens a suggestion card.The widget shows a suggestion<br>count and opens another review path;presentation varies by<br>subscription(<br>browser extension guide).|Use two ways in:a local cue for the active<br>context and a named place to review or<br>recover suggestions.Don’t make hover<br>the only entry.|
|Grammarly<br>Editor and<br>desktop|In the Editor,clicking a card locates the associated phrase;<br>cards support Accept,Dismiss,and Learn more.The desktop<br>app also supports clicking the underlined text or its widget<br>(<br>Editor guide,<br>desktop guide).|Keep the code anchor and review item<br>linked.Separate closing a preview,<br>dismissing a recommendation,and<br>changing a standing preference.|
|Superhuman Go<br>and Inline<br>Intelligence|The Grammarly agent in the Go extension uses underlines and<br>a sidebar list.In the Chrome Inline Intelligence flow,selecting<br>editable text reveals an icon;activating it opens a menu,and a<br>rewrite card allows comparison with the original before<br>applying(<br>Go browser guide,<br>Inline Intelligence guide).|Passive detection and user-initiated help<br>are separate entry points.Offer an explicit<br>Butler:Inspect Selection<br>command later;don’t assume that<br>selecting text is consent to open a menu,<br>send context,or act.|
|Cursor Tab|Grayed-out code is a preview distinct from committed code;<br>Tab accepts it,Escape or continued typing rejects it,and<br>partial acceptance is available.It also predicts multi-line edits<br>and navigation,including a separate portal for jumps to<br>another file.Snooze and per-file-type disable exist(<br>Tab<br>documentation,<br>Fusion announcement).|Show the smallest useful next action.A<br>read-only navigation suggestion can<br>name its destination;a future edit should<br>show a diff.Don’t use ghost text to convey<br>optional information or compete for Tab.|



|Product pattern|Documented interaction|What transfers to Butler|
|---|---|---|
|Cursor selected-<br>code actions<br>and review|Cursor IDE3.28,dated3November2026,retired the old<br>Cmd+K inline-edit prompt;Cmd+K now sends the selection to<br>Agent.The same release notes document screen-reader<br>support for Tab suggestions and keyboard-accessible inline-<br>diffKeep and Undo controls.Cursor describes Agent edits as<br>being applied as it works,with unwanted changes rejected<br>during review(<br>Cursor IDE3.28release notes,<br>Agent<br>documentation).|Treat the old inline prompt as a historical<br>reference,not the current product.Copy<br>scope visibility and accessible review<br>controls,not Agent’s apply-then-review<br>default for Butler’s first mutating<br>workflow.|
||VS Code shows a light bulb when relevant Code Actions exist,<br>and uses squiggles for diagnostics;actions can be opened|A gutter location fits IDE conventions,but<br>a red squiggle or lookalike light bulb|
|Native IDE cues|without the mouse.IntelliJ distinguishes intention actions<br>from problems and can show a preview or description(<br>VS<br>Code Code Actions,<br>IntelliJ intention actions).|would imply“fix this.”Use a distinct<br>shape plus a named,keyboard-operable<br>entry.|



## What the evidence does and does not say 

- Fewer can be better: Cursor reports that one Tab model made 21% fewer suggestions with a 28% higher acceptance rate on the suggestions it showed compared with its previous model. Its 25% acceptance threshold is an illustrative reward example, not a launch target for Butler; the result compares models and does not establish that a particular visual cue improved productivity (Cursor’s online RL write-up). 

- Timing is part of UX: Microso�ʼs human–AI guidelines favor context-sensitive timing, efficient invocation and dismissal, and limiting the service when uncertain. Iqbal and Bailey studied deferring notifications to task breakpoints in programming and diagram editing; that supports testing timing around work transitions, not assuming every save is a good moment (Microso� Research human–AI interaction guidelines, <u>Iqbal and Bailey, CHI 2008).</u> 

- Explanations can persuade without helping: In three task datasets studied by Bansal and colleagues, explanations increased acceptance of AI recommendations whether or not they were correct, without improving the complementary performance gains. Give users checkable evidence and a destination or diff, not a persuasive “AI thinks this will help” justification (Bansal et al., CHI 2021). 

- Disclosure is for optional detail: Nielsen Norman Groupʼs guidance differentiates contextual help from pushed interruptions and warns against hiding essential information in info tips. A tooltip is for supplemental text; an activated popover with buttons or links is a different component (NN/g on contextual help, <u>NN/g on info tips, Carbon on toggletips).</u> 

These sources establish documented behavior and design principles. They do not tell us which treatment Butlerʼs users will notice, how many false positives they will tolerate, or how Cursor and Grammarly performed in private interface experiments. The rankings and thresholds below are prototype decisions, not measured outcomes. 

## Choose the indicator by what it promises 

|Technique<br>Neutral gutter<br>marker|Best use<br>A recommendation belongs to a<br>line or symbol,but is optional.|Risk or failure mode<br>Competes with breakpoints,<br>Git change bars,and<br>diagnostic UI;a mark alone is<br>not a reliable button.|Butler call<br>Testfirst.Use as a range or line<br>cue with<br>Butler(1) and a<br>keyboard command as the action<br>path.Suppress it when the anchor<br>overlaps a diagnostic in the<br>prototype.|
|---|---|---|---|
|Labeled inline<br>cue/<br>CodeLens|A suggestion is attached to a<br>symbol and should be<br>understood on first encounter.|Adds visible weight and can<br>shi�the editor’s vertical<br>layout;can disappear when<br>CodeLens is disabled.|Test against the gutter.<br>Butler:Related test<br>opens the same preview.Only one<br>cue for the active context.|
|||Can look like a link,<br>|Reserve for prose,e.g.,a PR|
|Dotted<br>underline|The detail genuinely belongs to<br>a word,claim,or exact phrase.|spellcheck,or lint.Decorative<br>underlines don’t<br>communicate an accessible<br>action by themselves.|description or a workflow note.<br>Pair with a named<br>Contextor<br>Evidence control.|
|So�|Temporarily confirms which|Permanent fills can be<br>confused with selection,|Use for active preview only.|
|background<br>highlight|span an already-open item<br>refers to.|search matches,or a diff.<br>Large highlights don’t say<br>what to do next.|Don’t paint every opportunity in a<br>file.|
|Tooltip or<br>interactive<br>popover|Tooltip for a short,read-only<br>hint.Popover when the user<br>needs to inspect detail or use<br>controls while staying near the<br>source.|Hover-only cards fail on<br>touch;transient cards can<br>obscure the anchor or vanish<br>on the way to their controls.|Use an activated card in<br>surfaces Butler owns.In the<br>stock IDE prototype,use native<br>Quick Pick or a companion view;<br>don’t require a pixel-perfect<br>anchored card.|
|Status count/<br>review list|The suggestion spans a file,<br>task,or workflow,or the origin<br>is offscreen.|Easy to miss on its own;a<br>count that changes<br>constantly becomes<br>peripheral noise.|Keep one named route in all<br>variants.Treat status-only as the<br>baseline.Document whether the<br>count is for the active file rather<br>than the workspace.|
|Selection<br>action|User wants an explanation or<br>other help on a precise range.|Can hijack ordinary selection,<br>copying,or drag gestures.|Add later as an explicit command,<br>not as a pop-up on every selection.|
|Ghost text/<br>diff|Ghost text conveys an exact<br>insertion;a diffconveys a<br>proposed change to existing<br>material.|Ghost text looks like<br>autocomplete.A patch hides<br>consequences when<br>destinations,operations,or<br>affected files aren’t shown.|Skip ghost text.Use a diffonly<br>when Butler proposes to modify<br>something;show scope,and leave<br>Apply separate.|



Two adjacent examples sharpen the difference between information and action. Hypothesis lets readers click highlights or open a sidebar to find an annotation; the highlight is an address, not a command. GitHubʼs action is labeled <mark>Commit suggestion</mark> because applying a PR suggestion actually creates a commit. Butlerʼs labels should likewise distinguish <mark>View context</mark> , <mark>Open test fle</mark> i , <mark>Preview changes</mark> , and <mark>Apply changes</mark> (Hypothesis annotation basics, <u>GitHub suggested changes).</u> 

Prototype handoff 

## First workflow: find the related test 

On an eligible save in a fixture repository, Butler finds one matching test using a deterministic workspace rule. For example, a local fixture maps <mark>calculateTotal</mark> in <mark>src/checkout/totals.ts</mark> to <mark>tests/checkout/totals.test.ts</mark> ; Butler shows the gutter or CodeLens cue at the symbol only if the edited range matches that symbol. If the evidence only supports a file-level match, keep the suggestion in the status entry rather than pointing to an arbitrary line. Verify the destination exists, store the reason and document version, and surface at most one cue. A passive cue does not open a preview, steal focus, run tests, or modify the editor. 

|State|What the developer sees|What happens|
|---|---|---|
|Available|A gutter mark or<br>Butler:Related test,plus a file-<br>scoped<br>Butler(1) entry.In the pull-only variant,only the<br>common entry remains.|Continue editing normally.Activation is<br>available from the status item or<br>Butler:<br>Show Suggestions;CodeLens also<br>opens it in its own variant.|
|Preview<br>open|Open related test ·<br>tests/checkout/totals.test.ts · Why here?<br>“This workspace maps<br>calculateTotalto this test file.” ·<br>Open testfile / Dismiss suggestion.|Opening the preview does not open the test.<br>In native Quick Pick,use explicit action<br>items with a reason/path summary;keep<br>Open testfilea separate choice.<br>A�er navigation,preserve the normal editor<br>history so the user can return.|
|Closed or<br>dismissed|Escape closes the preview and makes the same item<br>recoverable.<br>Dismiss suggestionremoves this<br>instance.|Close or ignore is not negative preference<br>feedback.Provide<br>Pause Butler<br>separately before any persistent<br>personalization.|
|Expired|If the file,anchor,workspace,or target changes and the item<br>no longer checks out,the cue disappears.If already open,say<br>“This suggestion no longer matches”and disable the action.|Validate the active document and<br>destination before acting.No silent<br>retargeting or replacement of a preview the<br>user is reading.|



## Where to build it 

- Start native in VS Code. Use an editor decoration for the passive mark, CodeLens for the labeled variant, a single file-scoped status item and Command Palette entry for both, and native Quick Pick for the preview. Donʼt plan on a custom click handler for a decoration. Use a native side view if a richer review surface becomes necessary, and smoke-test the extension behavior separately in Cursor before claiming compatibility (VS Code extension <u>guides, VS Code API reference, status bar guidelines, webview guidelines).</u> 

- Keep render markers separate from document content. Donʼt inject persistent markup into code. Grammarlyʼs engineering team documented compatibility issues from inserting wrapper nodes and performance costs from keeping overlay geometry aligned. In a web editor Butler owns, use that editorʼs native view decorations or a visual range highlight with a separate accessible trigger. Store positions against a document version; for persistent prose anchors, add local context to disambiguate repeating text, and fail closed 

when ambiguous (Grammarly on underlines, <u>CSS Custom Highlight API, W3C Web Annotation Data Model).</u> 

- Avoid flicker and input overhead. Keep the first detection off the keystroke path. Recalculate a�er eligible saves, collapse duplicate suggestions, donʼt show while typing or composing text, and drop delayed results once the user has changed context. Profile on a large file and compare to the same editor without the extension. Grammarlyʼs own inputlag case study shows why underline rendering and overlap checks need their own performance budget (Grammarly input-lag case study). 

- Make access independent of the mark. Provide visible focus, meaningful labels, predictable keyboard order, and a no-pointer path. Escape should return focus to the initiating control or restore the editorʼs caret when opened by command. For a custom web card, test zoom, reflow, edges, touch, and screen readers; if hover/focus reveals supplemental author-controlled content, follow WCAG 1.4.13ʼs conditions. Use non-color signals and sufficiently sized controls; WCAG 2.5.8 generally requires at least 24 × 24 CSS px for web pointer targets, subject to its exceptions (WCAG 2.2, <u>WCAG hover or focus, WCAG target size, VS Code accessibility).</u> 

## What not to build for this test 

No floating assistant widget across apps, model training, keystroke capture, voice, automatic execution, multi-step routines, notification toasts, or broad telemetry. The first pass tests whether the UI can make one independently verifiable next step easier to find. Add a second workflow only when the first cue demonstrates value. For a future multistep workflow, fit the first card to a summary and a <mark>Preview workfow</mark> l action; put steps, destinations, permissions and effects in the preview before separate approval. 

## Validation that can change the decision 

Recruit eight IDE users for a short moderated test, including experienced Cursor and VS Code users, keyboard-heavy users, and, where feasible, assistive-technology users. Use matched fixture tasks and counterbalance variant order. Give participants an engineering goal, not a cue-finding instruction, and allow normal search or navigation as alternatives. Include a task where no suggestion should appear and another where a once-valid candidate expires. Hold the preview, candidate quality, eligible timing, and destinations constant across variants. Run separate screen reader and keyboard end-to-end QA even if the formative sample canʼt represent all access needs. 

|Measure|What to record|Initial decision rule|
|---|---|---|
|Unaided<br>discovery and<br>meaning|Did they find the relevant help without a<br>prompt?Before opening,did they think it meant<br>“optional next step,” “lint error,”or“something<br>already ran”?Record time from first eligible cue.|Aim for at least6of8to discover and correctly<br>interpret the candidate treatment.If the gutter is<br>missed or mistaken for a diagnostic,prefer the label.|
|Useful outcome|Time to open the correct test and resume the<br>task,compared with the pull-only baseline.<br>Check accuracy,not just how fast someone<br>clicks.|Advance the proactive cue only if it helps users reach<br>the correct test faster without a consistent<br>interruption cost.With eight participants,treat the<br>pattern as directional,not a statistically established<br>effect.|



|Measure|What to record|Initial decision rule|
|---|---|---|
||Extra clicks,unintended openings,focus loss,|An accidental action,broken keyboard path,stale or|
|Flow cost|surprise,and reported interruption.Watch users<br>during fast typing,scrolling,and repeated saves.|wrong-file open,or lost editor focus on passive<br>display is a fix-before-pilot defect.|
||Local test events:opportunity eligible,cue|High open rate is not success if users don’t finish|
|Usefulness|shown,preview opened,explicitly dismissed,|faster or are tricked into opening.Don’t count no-|
|versus|acted on,or expired;separate keyboard and|click as rejection.Keep fixture IDs and categorical|
|engagement|entry paths.Count per eligible opportunity and<br>per shown cue.|events only;omit raw code,file contents,filenames,<br>and keystrokes.|



Start by building the command, fixture mapping, and shared preview; that is the working pullonly baseline. Add the gutter and CodeLens treatments behind a prototype switch, then run the test. If neither proactive cue improves the outcome, keep the pull-only workflow and try a more frequent or costly next step rather than making the interface louder. 

