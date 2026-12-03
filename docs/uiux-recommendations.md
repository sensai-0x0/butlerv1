# UI and UX recommendations

An evaluation of Butler's interface as of the Glass & Enso overhaul (December 2026), and the rules that should outlive it. The token and component reference is [`design/design-system.md`](../design/design-system.md); a portable description of the style is [`design/styles.md`](../design/styles.md). Part 1 is the durable part: principles that hold whatever the next visual language is. Part 2 judges the two shipped surfaces against them. Part 3 is the work, in order.

Butler's interface has one job: **notice what a person repeats and offer the next step at the right moment, then get out of the way.** Everything below serves that sentence. A design choice that makes Butler more visible, more busy or more clever without making that job easier is a regression, however good it looks.

## Part 1. Principles that should not change

These are written to survive a redesign. When a future change conflicts with one, change the principle deliberately (with an ADR) or change the design.

### 1. Presence before panels

Butler is felt before it is opened. The enso mark is the product's primary surface; every panel is secondary. The mark has exactly five states, and every surface (menu bar, panel header, Chrome toolbar, Chrome popup, Butler bar) draws the same five:

| State | Shape | Colour | Motion |
|---|---|---|---|
| Listening | Open ring, 74% drawn | Ink at 42% | None |
| Noticed | Ring 90% drawn | Secondary ink | Turns once every 1.6 s while Butler checks |
| Offering | Closed ring with a dot | Enso green | One pulse when the offer arrives, then still |
| Recording | Closed ring with a dot | Record red | Breathes every 2.4 s |
| Paused | Ring 58% drawn, wide gap | Amber | None |

The mark is the only element that moves without being touched. If anything else starts animating on its own, Butler has become noisy.

### 2. One offer, a reason on request, an explicit choice

Show one suggestion at a time, in words a person would use ("Open client.ts"). The reason sits beside it ("You usually go there after saving orders.ts") with "Why?" for the evidence. Accepting and declining are two buttons with different weights. Escape never counts as declining: it closes the surface and leaves the offer where it was.

### 3. Colour is a signal, not decoration

Surfaces are neutral material. Colour appears only when it means something: enso green for "on" and "yes", record red only while teaching, amber only for paused, danger red only for deletion. A screen with no offer, no recording and nothing paused should be almost colourless. Never use the record red for errors, and never use green decoratively.

### 4. Motion answers the person

Two springs cover everything: **move** (response 0.35, damping 0.82) for views, width and sheets, and **pop** (response 0.30, damping 0.62) for presses, switches and toasts. Direction carries meaning: deeper slides in from the right, back slides out to the right, decisions rise from the bottom, more room widens the surface. Under Reduce Motion every one of these becomes a 120 ms crossfade, and the enso keeps its shape but stops moving. No entrance animations on content that simply loads.

### 5. Room grows with the work

Surfaces start small and grow only when the task needs it: 380 points for the Mac panel, plus 280 for "Why?", 640 for a goal or a running routine, the whole screen in Focus. Chrome starts at 340 and widens to 600 while recording. Growth is animated from the anchored corner so the eye can follow it. A surface should never be larger than what it holds; empty space inside a floating panel reads as something missing.

### 6. Asking first is a sheet; undoing is a toast

Anything that sends data off the Mac, deletes something or changes consent asks first, as a sheet that says what happens in plain words and names the way out ("Keep off", not "Cancel", when that is clearer). Anything that can be reversed does not ask; it happens and offers Undo in a toast for a few seconds. Never use both for the same action, and never ask about something trivially reversible.

### 7. Words are the interface

Sentence case everywhere. No all-caps labels, no tracking, no slogans. Name things by what people see, not by how they are built: "Learn my usual next file", not "Learning signal opt-in". An action keeps its name through the whole flow: "Forget routine" produces "Forgot 'Morning triage'". Empty states say what is missing and the one thing to do. Errors say what happened and how to fix it, without apologising.

### 8. Keyboard first, never focus-stealing

Every surface opens and closes from the keyboard and is fully usable without a pointer. Return accepts the primary action, Escape steps back one layer at a time (sheet, then "Why?", then the surface), and ⌘[ goes back. Opening a Butler surface never activates Butler or moves focus out of the app the person was in; passive changes (a new offer, an expiry) never take focus at all.

### 9. Accessibility is a floor, not a feature

Contrast pairs are checked when tokens build. Respect Reduce Motion, Reduce Transparency (a solid surface replaces glass) and Increase Contrast (hairlines thicken). Every control has a label that makes sense alone, switches report On and Off, and status changes (a new offer, a toast) are announced. Hit targets are at least 26 points.

### 10. Two surfaces, one vocabulary

The Mac and Chrome share tokens, copy and components by construction (`shared/design/tokens.json`, `shared/copy/strings.json`). A concept has one name on both ("Allowed sites", "Sent to your Mac"). Chrome is a thin surface: settings, consent and everything learned live on the Mac, and Chrome says so instead of duplicating them.

## Part 2. Evaluation

Ratings: **Strong** (meets the principle), **Partial** (right intent, gaps), **Weak** (works against it).

### Mac panel (Glass & Enso, December 2026)

| Principle | Rating | Evidence |
|---|---|---|
| Presence before panels | Strong | The live enso is in the menu bar and the panel header with all five states; a suggestion turns it green with "1". |
| One offer, a reason, a choice | Strong | Now leads with one offer, its reason and "Why?"; Open and Not now carry different weights; Escape closes without declining. |
| Colour is a signal | Strong | The panel is near-colourless at rest; green only on the offer, the primary button and switches that are on. |
| Motion answers the person | Strong | Two springs throughout; direction-aware sliding; sheets rise; Reduce Motion crossfades. |
| Room grows with the work | Partial | Width grows correctly, but the panel is a fixed 560 points tall, so a quiet Now shows a large empty middle. |
| Ask first, undo after | Strong | Learning off, cloud on, delete all and discard ask first; forgetting a routine undoes from a toast. |
| Words are the interface | Partial | The glass views are plain and sentence case. The Studio tools in Focus still open with slogans ("Quiet, by your rules.", "From intention to outcome.") set at display size. |
| Keyboard first | Partial | Return, Escape layering and ⌘[ work. Focus has no shortcuts for its sidebar, and "Why?" has none. |
| Accessibility floor | Partial | Labels, switch values and Reduce Motion are in place. Toasts are not announced to VoiceOver, and view titles are not marked as headers. |
| One vocabulary | Partial | "Stop offering this" in "Why?" only dismisses the current suggestion, the same as Not now; the name promises more than it does. |

What works and should be protected:

- **The glass drops from the mark and grows from that corner.** The transparent window lets the glass spring between shapes instead of the window jumping. Keep this architecture when adding views.
- **Focus absorbs the Studio.** One app with two densities is easier to learn than a panel plus a separate window.
- **Evidence as dots.** "5 of 6" drawn as filled and open dots makes the learning legible at a glance and is honest about misses.
- **Pure, tested geometry.** Navigation, sizing and window placement are value types with tests, so motion bugs can be caught without a screen.

What is not yet verified: the panel has been reviewed through offscreen renders (`GlassSnapshotTests`), which cannot show real vibrancy, click-through of the transparent window, or behaviour across Spaces and full-screen apps. Those need a run of the signed app.

### Chrome popup (as of the same date)

The popup predates Glass & Enso and has not been moved onto it.

| Principle | Rating | Evidence |
|---|---|---|
| Presence before panels | Weak | No enso header or status line. A small brand logo sits beside a mode pill, so the popup never says whether Butler is connected, listening or recording. |
| One offer, a reason, a choice | Partial | The candidate card exists, but it competes with run history on the same screen. |
| Colour is a signal | Weak | Switches that are on are near-black instead of enso green; Building fills a large red pill even before anything is recorded. |
| Motion answers the person | Partial | The mode thumb slides, but content swaps with a generic fade and rise rather than direction-aware movement. |
| Room grows with the work | Weak | A fixed 320 pixels with a large empty area under the footer; recording does not widen to show its steps. |
| Ask first, undo after | Partial | Discarding a recording happens without confirmation or undo. |
| Words are the interface | Partial | Plain copy, but "Not a workflow yet" and "Actions ⌘K" describe the system rather than what the person can do. |
| Keyboard first | Strong | ⌘K, arrow keys on the mode dial and Escape all work and are covered by end-to-end tests. |
| Accessibility floor | Partial | Live regions announce steps; the mode dial is a proper radio group. Focus rings are inconsistent with the Mac. |
| One vocabulary | Weak | Settings that belong to the Mac (learning, the presence cursor) are edited here as a long list, and the Mac's names ("Allowed sites", "Sent to your Mac") are not used. |

## Part 3. Recommendations, in order

### Now: finish the Mac panel

1. **Fit the height to the content on Now.** Measure Now's content and size the glass to it, between 300 and 560 points, so a quiet Now is short and an offer adds exactly its own height. Other views keep the full height because they scroll.
2. **Replace the Studio slogans with plain titles.** "Settings", "Goals", "Workflow", "Library", "Activity", each with one sentence saying what the tool does, at heading size rather than display size.
3. **Name "Stop offering this" honestly.** Until Butler can stop offering a specific suggestion permanently, the inspector's button should say "Not now" and do exactly what Not now does.
4. **Announce toasts and mark view titles as headers** for VoiceOver.
5. **Give Focus keyboard shortcuts:** ⌘1 to ⌘5 for Butler's sections, and ⌘Y for "Why?" on Now (Quick Look's key: "show me more about this").
6. **Run the signed app once** and confirm vibrancy, click-through, Spaces and full-screen behaviour, and that no Keychain prompt appears for the installed build.

### Next: rebuild the Chrome popup on Glass & Enso

Follow the approved design (the Chrome board of the Glass & Enso canvas):

1. **Header:** the enso mark and a status line ("Connected to your Mac", "Recording on github.com", "Not connected"), the same as the Mac panel's header.
2. **Mode:** a segmented control (Listening, Building) with a sliding highlight, not a coloured pill. Red appears only once recording has started.
3. **This site first:** a tinted block about the current site, either allowed (with the presence-cursor switch) or off (with "Allow on this site").
4. **Recording widens the popup to 600** and shows the recorded steps in a red-tinted column beside the main view, each step rising in as it is captured, with "Stop and send to Mac" and "Discard".
5. **Sliding views for "Sent to your Mac" and "Allowed sites"**, with the same back header as the Mac.
6. **Settings that live on the Mac stay on the Mac:** the footer says so and offers "Open Butler". Only site grants and the presence cursor are edited in Chrome.
7. **Offline is a first-class state:** "Butler for Mac isn't running" with "Try again", and an enso that says the same.
8. Use the same switch, buttons, toast and springs as the Mac, generated from the shared tokens.

Status: the "Now" list and this list were done on `feat/glass-enso-panel` in December 2026, with three deliberate differences.
- **Settings stay in Chrome:** settings that sync with the Mac (pause, learning, the presence cursor) remain editable in Chrome's Settings view (⌘K). Removing them would take away a control people use today. The view says they stay in step with the Mac.
- **Off on this site:** without the `tabs` permission Chrome cannot name a site you have not allowed, so this block offers "Choose sites" rather than "Allow on github.com".
- **Disconnected:** the enso is drawn as a broken (dashed) ring, so it never reads as loading. There is no "Try again" button yet, because the popup has no reconnect request in its contract.

### Later

- **Usual-next thresholds in "Why?"**: show "Needed to suggest" only once the Mac's learner exposes its real thresholds; never show a number the code does not use.
- **Day-stamped evidence:** label each dot with its day once the learner keeps transition dates per suggestion.
- **Height-fitting for every view**, not only Now, once views report their ideal heights.
- **Visual regression in CI:** compare `GlassSnapshotTests` and the Chrome screenshot run against approved images on every change to `UI/Glass` or `src/popup`.

### Never

- Inline or gutter suggestions, or Tab-to-accept (see the inline-suggestions research in `docs/processed/`).
- Badges, counters or colour that persist when there is nothing to act on.
- Onboarding tours, tooltips that appear on their own, or celebratory animation.
- Any surface that takes focus without a keypress or click from the person.

## How to check a change against this document

1. Render both surfaces: `BUTLER_GLASS_SNAPSHOTS=<dir> swift test --filter GlassSnapshot` in `core/macos`, and `BUTLER_SCREENSHOTS=<dir> bun run test:e2e` in `core/chrome/workflow-mirror`.
2. Look at the quiet state first. If it has colour, motion or empty space, something is wrong.
3. Turn on Reduce Motion, Reduce Transparency and Increase Contrast, and look again.
4. Use it with the keyboard only, then with VoiceOver.
5. Read every string aloud. If a sentence describes the system rather than what the person can do, rewrite it.
