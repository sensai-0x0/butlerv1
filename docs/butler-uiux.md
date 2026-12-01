Product principles
Principle	What it means for Butler	What Butler must never do
Ambient, not intrusive	Butler observes context and offers help only when relevant	Pop up on every keystroke or cover active content
Context-aware	It understands the app, window, selected text, and likely task	Make generic suggestions unrelated to the visible task
User-owned	The user chooses when to reveal, accept, dismiss, or disable assistance	Automatically rewrite, send, delete, or purchase without confirmation
Private by design	Screen understanding is local where possible and narrowly scoped	Capture or retain more screen content than a task requires
Native-feeling	It follows macOS conventions, keyboard behavior, and system appearance	Feel like a separate floating web app bolted onto macOS
Core experience model
Butler has four interaction states:

Dormant — A small menu-bar presence and optional edge affordance; no overlay is shown.

Aware — Butler has identified a supported context, such as selected text, a draft email, a webpage, or a document.

Offering — A compact contextual chip or card appears near the relevant content.

Working — The user opens Butler, provides an instruction, and Butler proposes or performs an action.

The transition from Aware to Offering should require a meaningful trigger: a selection, a substantial draft, a repeatable task, or an explicit hotkey. Butler should not infer an action merely because the user is typing.

Visual language
Layout scale
Use a compact, macOS-native visual scale:

Token	Value	Use
space-1	4 pt	Icon-to-label spacing
space-2	8 pt	Internal component padding
space-3	12 pt	Card padding
space-4	16 pt	Section spacing
radius-sm	6 pt	Chips, small buttons
radius-md	10 pt	Cards and panels
radius-lg	14 pt	Command palette / large popover
elevation-1	Subtle shadow + 1 px hairline	Contextual chip
elevation-2	Medium shadow	Expanded card
elevation-3	Strong shadow + dimmed backdrop	Modal confirmation
Typography
Use the system font stack—SF Pro on macOS—so Butler feels native and remains legible across display settings.

Role	Size / weight	Use
title	15 pt semibold	Panel title
body	13 pt regular	Primary explanation and actions
caption	11 pt regular	Source, timestamp, confidence, privacy note
mono	12 pt regular	Code, URLs, file paths, technical identifiers
Avoid decorative type. Butler’s visual hierarchy should communicate: what it noticed, what it can do, what will change, and how to undo it.

Color
Use system colors and semantic roles rather than a loud brand palette.

Token	Light mode	Dark mode	Meaning
surface	rgba(255,255,255,0.82)	rgba(30,30,32,0.82)	Overlay surface
text-primary	System label color	System label color	Primary content
text-secondary	System secondary label	System secondary label	Metadata
accent	Butler brand blue	Butler brand blue	Butler identity and primary action
success	System green	System green	Completed / safe action
warning	System orange	System orange	Uncertain context or irreversible action
danger	System red	System red	Destructive action
focus	System accent	System accent	Keyboard focus ring
Use color as a secondary signal, never the only signal. Pair it with icons, labels, and accessible contrast.

Component library
Context chip
The default Butler surface: a small pill or icon-only chip anchored near the relevant content.

Height: 28–32 pt.

Maximum width: 220 pt before truncation.

Shows one concise insight or action: “Draft reply,” “Summarize selection,” “3 issues found.”

Expands on click, hover after a delay, or ⌥Space.

Disappears when context becomes irrelevant or the user dismisses it.

Rule: One chip per active context. Do not stack multiple Butler chips over the same text block.

Context card
A small non-modal card for one suggestion or insight.

Width: 280–360 pt.

Contains: context label, recommendation, primary action, secondary actions, and a confidence/source line.

Anchors to the selection or relevant UI element, but repositions to remain visible.

Never covers the text being edited; shift above, below, or beside it.

Supports Escape to dismiss and Tab-based keyboard navigation.

Example:

Selected text
“Please find attached the report…”
Butler suggests: Make the request more specific.
[Improve wording] [Explain] [Dismiss]

Action sheet
For multiple possible actions, use a compact action sheet rather than a full panel.

Shows 3–5 highly relevant actions.

Groups actions by type: Understand, Improve, Organize, Automate.

Displays a short preview of the intended effect for risky actions.

Keeps destructive actions visually separated and requires confirmation.

Butler panel
The expanded workspace for multi-step tasks, history, settings, and review.

Default width: 360 pt.

Maximum width: 480 pt.

Can dock to the right edge, float beside the active window, or open as a centered command palette.

Uses three primary regions: Context, Conversation/Actions, and Results.

Maintains the user’s host-app focus whenever possible.

Progress and result states
Butler should make machine work legible without demanding attention.

State	UI treatment
Thinking	Compact inline progress indicator; no full-screen blocking spinner
Ready	Result preview with clear Apply / Discard actions
Applied	Brief success confirmation and an Undo affordance
Needs input	Specific question or missing detail, not a vague error
Failed	Plain-language reason, retry action, and manual alternative
Restricted	Explanation of the permission or app limitation, plus a path to enable it
Screen understanding
Butler’s “understanding” layer should be structured, not a raw screenshot dump.

Context object
Every observation becomes a normalized context object:

json
{
  "app": "Mail",
  "surface": "compose_window",
  "text_block": {
    "id": "draft_body_1",
    "role": "editable_text",
    "content_scope": "selection",
    "text": "…",
    "caret": 184,
    "selection": [140, 205]
  },
  "ui_context": {
    "window_title": "New Message",
    "visible_elements": ["subject", "recipient", "body", "send"],
    "likely_task": "email_reply"
  },
  "confidence": 0.86,
  "privacy": {
    "redacted_fields": ["recipient_email"],
    "retention": "session_only"
  }
}
Context hierarchy
Butler should reason in this order:

Explicit user intent — selected text, typed command, hotkey, or chosen action.

Active surface — focused app, window, tab, and editable field.

Content semantics — document type, email draft, form, code, spreadsheet, webpage.

Task pattern — reply, summarize, extract, compare, fill, organize, automate.

Environmental constraints — permissions, offline state, app support, sensitive-content detection.

Confidence and uncertainty
Every inferred context needs a confidence score and a visible rationale when the stakes are high.

Confidence	UI behavior
High, 0.85+	Show the suggested action directly
Medium, 0.60–0.84	Show a neutral prompt: “Butler can help with this selection”
Low, below 0.60	Do not proactively surface; remain available through the menu-bar icon or hotkey
Sensitive content detected	Suppress content preview; ask for explicit permission before processing
Permission and privacy UX
Butler’s most important UX surface may be its permission flow. macOS requires explicit user approval for Accessibility access, and users can review or revoke that access in Privacy & Security settings.

Permission sequence
Explain the capability in plain language before opening System Settings.

State precisely what Butler can observe and why.

Request only the permission needed for the selected feature.

Show a live “what Butler can see now” status.

Provide one-click paths to pause, limit, or remove access.

Permission copy
Butler needs Accessibility access to understand the app you’re using.
It can read the active window’s structure and text context to offer relevant help. Butler does not need this permission to use its own notes, settings, or manually pasted text.

For event control:

Butler needs permission to interact with apps on your behalf.
This lets it apply an edit, fill a form, or complete an action only after you approve it.

Apple advises requesting only necessary access, being transparent about data use, and giving users precise control; its Accessibility permission model also requires explicit user action in Privacy & Security.

Privacy states
Butler should expose a persistent, glanceable privacy status:

Local only — Context is processed on-device.

Cloud processing — Clearly identifies when content leaves the device.

Paused — No observation or processing.

Session-only — Context is discarded when the task or session ends.

Sensitive content — Butler detects likely private material and requires explicit confirmation.

Never imply that “understanding the screen” means unlimited surveillance. The UI should make scope, duration, and destination obvious.

Interaction patterns
Selection-first
Selection is Butler’s safest primary trigger.

User selects text → Butler shows a lightweight chip.

User clicks the chip or presses a shortcut → Butler offers relevant actions.

Butler proposes a scoped change to that selection only.

Applying a change preserves undo and shows a before/after preview.

Command-first
For broader tasks, use a command palette:

Trigger: ⌥Space or a user-configurable shortcut.

Input: natural-language instruction.

Output: interpreted plan, affected scope, and confirmation.

Confirmation is mandatory for actions that modify external state.

Example:

“Summarize the open article into five bullets and save it to Notes.”
Butler: “I’ll summarize the visible article and create a new note in Notes. Continue?”

Ambient-first
For repeated workflows, Butler can offer a saved routine—but only after the user has successfully completed it manually at least once.

Show the routine as a suggestion, not an automatic behavior.

Let the user name, edit, schedule, or delete it.

Display exactly which apps, fields, and actions it will touch.

Require confirmation for first-run and any changed scope.

Motion and feedback
Motion should communicate causality, not entertain.

Interaction	Motion
Chip appears	120 ms fade + 4 pt upward shift
Card opens	160 ms scale from 0.98 to 1.0
Panel opens	200 ms slide/fade, preserving host-app focus
Action applied	160 ms highlight over changed range, then fade
Error	No shake; use a clear inline message and recovery action
Loading	Indeterminate progress under 1 second; determinate progress beyond that
Respect Reduce Motion. All essential information must remain available without animation.

Accessibility
Butler must be usable without sight, sound, or precise pointer control.

Provide full VoiceOver labels for every control, including contextual chips.

Announce context changes politely, without interrupting active typing.

Ensure all actions are reachable by keyboard.

Maintain visible focus rings and logical tab order.

Meet macOS minimum type and target-size guidance; Apple lists 13 pt default text size and 28 × 28 pt default control size.

Support increased contrast, reduced transparency, and Dynamic Type-like scaling where applicable.

Do not rely on color alone to communicate status.

Apple’s accessibility documentation emphasizes exposing interface structure and capabilities through the accessibility hierarchy, which is also the technical foundation Butler needs for reliable screen understanding.

Technical UI architecture
On macOS, Butler’s UI should be implemented as a non-activating auxiliary panel, not a regular app window. NSPanel is designed for auxiliary functionality, and nonactivatingPanel prevents the panel from activating Butler’s own app when interacted with.

Recommended window model:

Menu-bar controller: Always-available entry point, status, pause/resume, and settings.

Context chip layer: One or more tiny NSPanels anchored to relevant screen regions.

Context card layer: A separate non-activating panel for a single suggestion.

Butler panel: A larger panel for conversation, workflows, history, and settings.

Confirmation layer: A modal or sheet-like surface for irreversible actions.

Layer rules
Layer	Focus behavior	Dismissal
Context chip	Does not take keyboard focus	Auto-hide, Escape, click outside
Context card	Takes focus only when explicitly opened	Escape, click outside, context change
Butler panel	Takes focus when opened intentionally	Escape, close button, hotkey
Confirmation	Takes focus and blocks accidental action	Explicit Confirm / Cancel
Content and copy system
Butler’s voice should be calm, specific, and non-anthropomorphic.

Situation	Good copy	Avoid
Context detected	“Butler can help with this selection.”	“I noticed you are writing an email!”
Suggestion	“Make the request more specific.”	“Your writing is bad.”
Applying change	“Replace selected text with the suggested revision?”	“Optimizing your document…”
Uncertainty	“Butler isn’t sure this is a task list. What would you like to do?”	“I understand exactly what you need.”
Permission	“Butler needs Accessibility access to understand the active window.”	“Allow full access to your Mac.”
Failure	“Butler couldn’t read this field. Try selecting the text instead.”	“Something went wrong.”
Copy rules
Lead with the user’s goal, not the AI’s capability.

Name the affected scope: “this selection,” “this draft,” “this webpage.”

Use verbs that match the actual action: replace, insert, create, move, send, delete.

Never use “just,” “simply,” or “automatically” for consequential actions.

Always make undo visible after a mutation.

Design tokens
json
{
  "color": {
    "accent": "systemBlue",
    "surface": "materialPopover",
    "textPrimary": "labelColor",
    "textSecondary": "secondaryLabelColor",
    "success": "systemGreen",
    "warning": "systemOrange",
    "danger": "systemRed"
  },
  "spacing": [4, 8, 12, 16, 24],
  "radius": { "sm": 6, "md": 10, "lg": 14 },
  "type": {
    "title": { "size": 15, "weight": "semibold" },
    "body": { "size": 13, "weight": "regular" },
    "caption": { "size": 11, "weight": "regular" }
  },
  "motion": {
    "fast": 120,
    "base": 160,
    "panel": 200,
    "easing": "easeOut"
  }
}
MVP scope
Build the smallest version that proves the core promise: Butler understands a bounded context and helps with a bounded action.

Phase 1: Selection assistant
Menu-bar icon and global hotkey.

Selection-triggered context chip.

Three actions: Explain, Improve, Extract.

Before/after preview and explicit Apply.

Local-only processing for selected text.

Phase 2: Active-window awareness
Focused-app and window-title detection.

Support for common editable surfaces.

Context cards with confidence and source.

Per-app enable/disable controls.

Permission onboarding and privacy dashboard.

Phase 3: Workflow assistant
Multi-step task planner.

Saved routines.

Cross-app actions with explicit confirmation.

Undo/history and audit log.

Sensitive-content safeguards and granular retention controls.

The defining product decision is this: Butler should be a small, trusted layer above the Mac—not another app the user has to manage. Its UI should disappear when unused, explain itself when it appears, and always leave the user in control of what it sees and changes.
