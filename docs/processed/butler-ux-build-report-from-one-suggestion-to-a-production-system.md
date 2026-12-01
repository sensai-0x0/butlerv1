---
title: "Butler UX build report From one suggestion to a production system"
source: "../Butler UX build report  From one suggestion to a production system.pdf"
---

# Butler UX build report: From one suggestion to a production system 

Tonightʼs target: In desktop VS Code, edit and save one fixture source file, see <mark>Butler · 1</mark> , open a preview, and explicitly choose whether to open its related test. That is the entire prototype. The first build tests whether Butler can make a useful next step easy to notice and inspect without interrupting the work. 

<mark>[PROTO]</mark> Build tonight. <mark>[MVP]</mark> Add for a small pilot a�er the prototype works. <mark>[PROD]</mark> Add for a wider or higher-risk release. Each item has one chip showing the earliest stage that needs it. Items also marked <mark>[PROTO]</mark> in the runbook are the implementation steps for tonight, not additional features. 

## Tonightʼs build order 

- <mark>[PROTO]</mark> Scaffold and prove activation. Use Microso�ʼs extension generator with Node.js and Git installed. Pick a desktop JavaScript extension, leave it unbundled if asked, open the generated folder in VS Code, and press F5 to open the Extension Development Host. Run the scaffoldʼs Hello World command once before changing anything. Use a scratch folder, not an existing product repository (VS Code’s first extension walkthrough). 

- <mark>[PROTO]</mark> Set up a two-file fixture. In a separate local demo workspace, create <mark>src/checkout/totals.ts</mark> and <mark>tests/checkout/totals.test.ts.</mark> Put a small <mark>calculateTotal</mark> function in the source file and a comment in the test file. No compiler, test runner, package install in the fixture, or actual test execution is required. Turn Auto Save off in the demo workspace so a deliberate save controls the walkthrough. 

- <mark>[PROTO]</mark> Build one end-to-end path. Replace the scaffold command with <mark>Butler: Show Suggestion,</mark> install the starter below, and run F5 again. Open the fixture in the development host. Edit and save <mark>totals.ts,</mark> open the suggestion, read the exact destination and reason, and choose Open test file. Stop and fix this path before styling anything. 

- <mark>[PROTO]</mark> Prove the loop works without a mouse. Invoke the same command from the Command Palette and press Escape. Confirm the suggestion is still available. Open it again, select Dismiss suggestion, and confirm the chip disappears. Finish the smoke tests below; once they pass, record the demo. Donʼt spend tonight on a gutter icon or a model. 

## Cue, highlighting, and discoverability 

- <mark>[PROTO]</mark> One named status chip. Show <mark>Butler · 1</mark> only when the last check found a valid suggestion for the active file. Hide it at zero; keep the Command Palette command available. If the target is deleted externally, revalidate on the next save or preview action rather than adding a filesystem watcher tonight. In stock VS Code this is a native status item, not a custom pill: use the right side, the host theme, and no warning colors or animation. Set the accessible name to “Butler, 1 suggestion for the active file” (VS Code’s <u>status bar guidelines, VS Code’s status item API).</u> 

- <mark>[MVP]</mark> Labeled inline cue versus gutter marker. Compare <mark>Butler: Related test</mark> as CodeLens with a small neutral gutter mark and the chip-only baseline. Keep the same preview and candidate in each version. Use a line-local cue only when Butler can verify the relationship to that symbol or line; a file-level relationship belongs in the chip or list. A stock editor decoration can convey location and support a hover message, but its documented options donʼt expose a click handler. Keep the named chip and command as action routes (VS Code’s language feature guide, <u>decoration options).</u> 

- <mark>[MVP]</mark> Highlight the active anchor, not every potential target. When a user selects a review item, reveal its verified place in the source and use a brief, quiet highlight if it helps locate the span. Donʼt highlight on every save or treat color alone as a control. Avoid a red squiggle, the native light-bulb metaphor, and anything that resembles a breakpoint or selection; VS Code already uses squiggles and light bulbs for diagnostics and Code Actions (VS Code’s refactoring guide). 

- <mark>[MVP]</mark> Explicit selection entry. Offer <mark>Butler: Inspect Selection</mark> when explaining selected code or prose is a validated use case. Capture the range only when invoked. Donʼt open a menu on drag-select, intercept copy, or assume selection authorizes sharing content. Superhumanʼs Inline Intelligence provides a reference for selection, activation, and review as separate actions (Inline Intelligence guide). 

- <mark>[PROD]</mark> Exact phrase annotations for prose surfaces. On an owned PR or notes surface, use a dotted underline and a named <mark>Context</mark> or <mark>Evidence</mark> control only when the extra detail belongs to that span. Use a file- or paragraph-level control for broader information. Render the annotation separately from saved text. On text that can change, re-anchor by version, quoted span and nearby context; if the match is ambiguous, remove the visual anchor rather than pointing to the wrong phrase (MDN Custom Highlight API, <u>W3C Web Annotation Data Model).</u> 

## Preview, explanation, and action 

- <mark>[PROTO]</mark> One short preview with a verifiable reason. Use a native Quick Pick titled <mark>Butler: Related test</mark> with a path, a short reason, and precisely named actions. The Open test file row shows <mark>tests/checkout/totals.test.ts</mark> and “Why here? The demo workspace maps this source file to this test.” Opening the picker is not approval to open the file. Native Quick Pick items have label, description, and detail fields, which fit this first interaction without building a custom panel (VS Code Quick Pick guidance, <u>QuickPickItem API).</u> 

- <mark>[PROTO]</mark> Three distinct outcomes. Open test file navigates and does not run a test. Dismiss suggestion suppresses the current candidate for the current document version. Escape just closes the preview and leaves it recoverable. Neither opening the preview nor doing nothing is consent or negative preference feedback. 

- <mark>[MVP]</mark> Read-only tooltip versus actionable card. Use a tooltip only for short, nonessential copy. If a card has links, buttons, detailed evidence, or multiple choices, open it explicitly in a companion view or non-modal popover where Butler controls the surface. Give it predictable focus, Escape, and a way back to the originating line; never put a blocker or required step behind hover. If a web preview appears on hover or focus, apply the applicable WCAG conditions for persistence, dismissibility, and hoverability (Carbon on <u>toggletips, WCAG on hover or focus).</u> 

- <mark>[MVP]</mark> Review queue for multiple candidates. When real pilot workflows create more than one useful candidate, add a native list with scoped counts. Rows show action, reason, and destination, and opening a row brings the user to the original context where possible. Make the chip count reflect actionable items in its stated scope, not hidden candidates, dismissals, or completed work. Grammarlyʼs inline marks plus sidebar illustrate why local detection and a recoverable review surface can coexist (Grammarly Editor guide, <u>VS Code Views guidelines).</u> 

- <mark>[PROD]</mark> Show mutations before committing them. For a suggested edit, show a diff, affected paths, and the current state against which the edit was proposed. If that state changes, block Apply and regenerate the preview on request. Use a precise action label such as <mark>Apply local edit;</mark> offer undo where possible. Donʼt use ghost text for general information or take over Tab: Cursor uses it to preview and accept a specific completion (Cursor Tab docs). 

- <mark>[PROD]</mark> Preview multi-step or external effects. Show what will happen, which workspace or account receives each step, what data leaves the machine, and which steps cannot be undone. Require separate, explicit approval before writes, sends, runs, or other consequential effects. Donʼt label a real side effect <mark>Continue</mark> or <mark>Accept.</mark> GitHubʼs <mark>Commit suggestion</mark> is an example of naming the outcome directly (GitHub’s suggestion workflow). 

## Timing, state, and control 

- <mark>[PROTO]</mark> One deterministic recipe. Match the active fixtureʼs exact source URI, use a fixed relative target inside the same workspace folder, and verify the target exists. Store the candidate in memory with source URI, source document version, target URI, and a reason. On preview open and before navigation, check the candidate still belongs to the active file and version. Recheck the target before opening; if evidence or the file is missing, do nothing. VS Code exposes a document version and a save event for this (VS Code <u>TextDocument and workspace APIs).</u> 

- <mark>[PROTO]</mark> Fail quietly when the context changes. Invalidate candidates when the user edits the source, changes editor, or the saved source no longer qualifies. Donʼt have a late filesystem result light up the wrong file; use a generation token or equivalent guard. Repeat saves of the same version should not re-show a dismissed suggestion. A newly edited and deliberately saved version may qualify again. 

- <mark>[MVP]</mark> Choose when not to suggest. Distinguish deliberate save, Auto Save, and other background events before rolling out to real users. Add deduplication, a per-context cap, expiry, and pause/snooze; offer an on-demand route while proactive display is paused if practical. Consider a�er-save and a�er-task-completion timing as separate hypotheses. Research on interruption timing supports testing natural breakpoints, but a save is only a proxy for one (Iqbal and Bailey, CHI 2008, <u>Microso� human–AI interaction guidelines).</u> 

- <mark>[MVP]</mark> Separate dismissal from preferences. Provide <mark>Dismiss this suggestion</mark> , <mark>Pause suggestions,</mark> and later <mark>Don't suggest this recipe in this workspace</mark> as distinct controls with distinct effects. State when a pause expires and where a rule can be changed. Closing a preview, keyboard dismissal, and continuing to type should not silently train a preference. 

- <mark>[PROD]</mark> Earn personalization. Use an editable, resettable profile with explicit controls over what is learned. Learn from stronger signals such as repeated completed actions and 

explicit preferences, not ignored badges. Keep local and synced data distinct, and withhold suggestions on conflicting evidence. Cursorʼs reported improvement from surfacing fewer, better-targeted predictions supports testing selective delivery, not copying its acceptance thresholds (Cursor’s Tab training write-up). 

## Accessibility, quality, and measurement 

- <mark>[PROTO]</mark> Keyboard parity and no focus the�. Check the entire journey via Command Palette, arrows, Enter, and Escape. Confirm typing, editor selection, and normal save behavior are unchanged before activation. Use text for the count and actions, not color or an icon alone. Donʼt add a global keybinding tonight; use the hostʼs command route (VS <u>Code accessibility guidance).</u> 

- <mark>[MVP]</mark> Test with real editor conditions. Cover light, dark and high-contrast themes; keyboard-only and screen-reader workflows; large and multi-root workspaces; diff editors; rapid edits and saves; deleted targets; no workspace; and Cursor compatibility as a separate smoke test. For owned web surfaces, include pointer target size, reflow, visible focus, and screen reader labels; WCAG 2.2ʼs target-size rule has explicit exceptions, including certain inline text targets (WCAG 2.2, <u>WCAG target size).</u> 

- <mark>[MVP]</mark> Measure useful outcomes, not clicks. In the earlier proposed eight-person formative study, counterbalance chip-only, gutter, and labeled inline cues. Ask participants to find the right test, not to find Butler. Record unaided discovery, whether the cue was mistaken for a diagnostic, time to correct destination, and unwanted interruptions. Advance an inline cue only if it improves the task without a consistent cost. A small formative study is directional, not a statistical launch claim. 

- <mark>[MVP]</mark> Instrument only what can change the decision. Use consented test or pilot events such as <mark>eligible, shown</mark> , <mark>preview_opened, dismissed</mark> , <mark>opened_target</mark> , and <mark>expired.</mark> Measure per eligible opportunity and per cue shown; separate successful navigation from opening a preview. Omit raw code, paths, keystrokes, and source text. Donʼt add analytics to tonightʼs fixture. 

- <mark>[PROD]</mark> Gate trust, permissions, and rollout. Keep permission checks on execution paths, not just in the visible UI. Define behavior in restricted or untrusted workspaces, limit external access to the featureʼs actual scope, and add rollback controls, audit trails for consequential actions, and performance regression checks. Grammarlyʼs engineering write-ups are a caution against costly layout work on the keystroke path; VS Codeʼs trust guide explains what host restrictions do and donʼt cover (Grammarly on input lag, <u>VS Code Workspace Trust for extensions).</u> 

## Copy-paste starter and demo checks 

- <mark>[PROTO]</mark> Generate the scaffold. From a parent folder for scratch work, run: 

npx --package yo --package generator-code -- yo code 

Keep the generated <mark>engines.vscode, main,</mark> and <mark>.vscode/launch.json.</mark> In <mark>package.json,</mark> set or merge these fields; replace the scaffoldʼs existing demo command so it matches the code. Edit the JavaScript module named by the manifestʼs <mark>main</mark> field (VS Code extension setup). 

{ "activationEvents": ["onStartupFinished"], "contributes": { "commands": [ { "command": "butler.showSuggestion", "title": "Butler: Show Suggestion" } ] } } 

<mark>[PROTO]</mark> Use one JavaScript module. Paste this into the scaffoldʼs entry module. This expects a local desktop workspace open in the Extension Development Host, with the two fixture files described earlier. The stated dismissal scope, one candidate and no background persistence are intentional; this is not production extension code. 

const vscode = require('vscode'); const command = 'butler.showSuggestion'; const sourceParts = ['src', 'checkout', 'totals.ts']; const targetParts = ['tests', 'checkout', 'totals.test.ts']; const active = () => vscode.window.activeTextEditor?.document; const uriKey = uri => uri.toString(); async function isFile(uri) { try { const stat = await vscode.workspace.fs.stat(uri); return Boolean(stat.type & vscode.FileType.File); } catch { return false; } } function activate(context) { const chip = vscode.window.createStatusBarItem( 'butler.suggestion', vscode.StatusBarAlignment.Right, 10 ); chip.name = 'Butler suggestion'; chip.text = 'Butler · 1'; chip.command = command; chip.accessibilityInformation = { label: 'Butler, 1 suggestion for the active file' }; let candidate; let epoch = 0; const dismissedVersions = new WeakMap(); let previewOpen = false; function clear() { epoch++; candidate = undefined; chip.hide(); } function isCurrent(item) { const doc = active(); return candidate === item && doc && !doc.isDirty && uriKey(doc.uri) === item.source && doc.version === item.version; 

} 

async function refresh(doc) { if (active() !== doc) return; clear(); const ticket = epoch; const folder = vscode.workspace.getWorkspaceFolder(doc.uri); if (!folder || folder.uri.scheme !== 'file') return; const source = uriKey(doc.uri); const version = doc.version; if (source !== uriKey(vscode.Uri.joinPath(folder.uri, ...sourceParts))) retur if (dismissedVersions.get(doc) === version) return; const target = vscode.Uri.joinPath(folder.uri, ...targetParts); if (!(await isFile(target)) || ticket !== epoch || active() !== doc || doc.version !== version || doc.isDirty) return; candidate = { source, version, target }; chip.show(); } async function showSuggestion() { if (previewOpen) return; previewOpen = true; try { const item = candidate; if (!item || !isCurrent(item) || !(await isFile(item.target)) || !isCurrent(item)) { if (candidate === item) clear(); await vscode.window.showQuickPick( ['No suggestion for the active file'], { title: 'Butler', placeHolder: 'Save the demo source file to check' } ); return; } const choice = await vscode.window.showQuickPick([ { id: 'open', label: 'Open test file', description: targetParts.join('/'), detail: 'Why here? The demo workspace maps this source file to this tes }, { id: 'dismiss', label: 'Dismiss suggestion' } ], { title: 'Butler: Related test', placeHolder: 'Choose an action, or Esc if (!choice || !isCurrent(item)) return; if (choice.id === 'dismiss') { dismissedVersions.set(active(), item.version); clear(); } else if (choice.id === 'open') { const exists = await isFile(item.target); if (!isCurrent(item)) return; clear(); if (!exists) return; try { await vscode.window.showTextDocument(item.target, { preview: true }); } catch { // The file may have disappeared between checking and opening. } 

} } finally { previewOpen = false; } } context.subscriptions.push( chip, vscode.commands.registerCommand(command, showSuggestion), vscode.workspace.onDidSaveTextDocument(refresh), vscode.workspace.onDidChangeTextDocument(event => { if (event.contentChanges.length && event.document === active()) clear(); }), vscode.window.onDidChangeActiveTextEditor(clear) ); } module.exports = { activate }; 

[PROTO] Smoke-test before showing anyone. The expected outcomes below define completion. Test from a clean Extension Development Host window; a browser editor or demo screenshot is not a substitute for checking native focus and keyboard behavior. 

|Try this|Pass condition|
|---|---|
|Open and type in<br>totals.ts<br>without saving|No chip or pop-up appears while typing.|
|Save<br>totals.tswith the mapped<br>test present|One chip appears without moving focus.Both chip and Command Palette open<br>the same preview.|
|Press Escape|Preview closes,no file opens,and the chip remains.|
|ChooseOpen testfile|Only the mapped file opens.No terminal command runs and no file changes.|
|Return to the source,save,and dismiss|The chip disappears;a repeat save without an edit does not re-show the<br>dismissed item.|
|Edit the source,switch editors,or<br>delete the test|A source edit or editor switch removes the current cue.A missing target cannot<br>be opened,including if deleted while the picker is open.|
|Save a different file or open a<br>workspace without the fixture|No proactive cue appears.The Command Palette route remains usable.|



The stopping point is a working, keyboard-operable demo of notice → inspect → choose, including the no-suggestion case. If it isnʼt working yet, fix the fixture and state transitions. If it is, show it to someone without explaining what the chip means and see what they do before adding another feature. 

