# Glass & Enso: the Butler design system

The reference for how Butler looks, moves and speaks on every surface: the Mac panel, the Butler bar, the Mac menu bar, the Chrome popup and the Chrome toolbar. It records what ships. The reasons and the review behind it are in [`docs/uiux-recommendations.md`](../docs/uiux-recommendations.md); a portable description of the style for building it elsewhere is in [`styles.md`](styles.md).

> One pane of glass that stays quiet until it has something to offer. The enso is the only thing that moves on its own, and colour appears only when Butler has something for you.

## Sources of truth

| What | Where | Rule |
|---|---|---|
| Colour, spacing, radii, type sizes, motion, surface sizes | `shared/design/tokens.json` | Edit here, then run `python3 shared/design/build_tokens.py` (or `bun run tokens`). It fails on a contrast violation. |
| Generated themes | `core/macos/Sources/ButlerMacHost/UI/Generated/DesignTokens.swift`, `core/chrome/workflow-mirror/src/ui/tokens.generated.{css,ts}` | Never edit. Lint fails if stale. |
| User-facing strings shared by both apps | `shared/copy/strings.json` | Generated into `ButlerCopy.swift` and `copy.generated.ts`. |
| Mac components | `core/macos/Sources/ButlerMacHost/UI/Glass/` | Build new Mac UI from these. |
| Chrome components | `core/chrome/workflow-mirror/src/popup/glass.css`, `GlassParts.tsx`, `EnsoMark.tsx`, `Switch.tsx`, `ModeDial.tsx` | Build new popup UI from these. |
| Toolbar icon | `core/chrome/workflow-mirror/scripts/enso-icons.swift` | Regenerates `public/icon/*.png`. |
| Approved design boards | `design/prototypes/` | The visual source the code was built from. Read-only reference. |

## Colour

Surfaces are neutral; colour is a signal. Every value has a light and a dark variant, and the pairs below are contrast-checked at build time.

| Token | Light | Dark | Meaning | Use only for |
|---|---|---|---|---|
| `accent` (enso) | `#4A6656` | `#8FB09B` | On, yes, an offer | Primary buttons, switches that are on, the offering enso, links |
| `record` | `#B5412F` | `#E2705B` | Teaching a routine | Recording only. Never errors. |
| `warning` (amber) | `#A35A00` | `#F0A44B` | Paused, uncertain | The paused enso and pause control |
| `danger` | `#B3261E` | `#F2786C` | Deletion | Destructive buttons and their sheets |
| `success` | `#2E7D4F` | `#5FBF83` | Done | Completed results |
| `surface` | `#F7F8F7` | `#17201B` | Paper / ink cloth | Glass fallback, sheets, Chrome background |
| `raised` | `#FFFFFF` | `#212C26` | Fields, raised rows | Inputs, the segmented control's highlight |
| `textPrimary` (ink) | `#1C231F` | `#E9EEEA` | Primary content | Titles, body |
| `textSecondary` (ink 2) | `#56615A` | `#A3AFA7` | Metadata | Reasons, status lines, counts |
| `line` | `#DBE1DC` | `#2F3B34` | Hairlines | Legacy surfaces; glass uses the derived hairline below |
| `onAccent` | `#FFFFFF` | `#17201B` | Text on enso or record | Labels inside filled buttons |

Derived values, computed from the tokens rather than stored:

| Name | Recipe | Use |
|---|---|---|
| Hairline | ink at 10% | Dividers on glass |
| Hover | ink at 6% | Row and ghost-button hover, quiet blocks |
| Idle | ink at 42% | The listening enso, unchecked rings |
| Enso tint | enso at 13–14% | The offer block, the selected row, "this site" |
| Record tint | record at 8–10% | The recording block and the steps column |
| Scrim | black at 18% | Behind a sheet |

Contrast pairs enforced by `build_tokens.py`: ink and ink 2 on surface (4.5:1), ink on raised (4.5:1), on-accent on enso and on record (4.5:1), danger and warning on surface (4.5:1), enso, record and success on surface (3:1).

## Material and elevation

| Layer | Mac | Chrome |
|---|---|---|
| Glass pane | `NSVisualEffectView`, material `.popover`, blending `.behindWindow`, with a surface wash at 45% (light) or 35% (dark) | Solid `surface` (no backdrop sampling in an extension popup) |
| Rim | Inner 0.5 pt stroke, white at 60% (light) or 12% (dark) | Not drawn (the browser frames the popup) |
| Edge | Outer 0.5 pt stroke, black at 16% (light) or 50% (dark) | Not drawn |
| Shadow | Black at 28%, 30 pt radius, 18 pt down | Browser-provided |
| Sheet | Opaque `surface`, 12 pt radius, shadow black 20%, 20 pt radius, lifted 4 pt | Not used yet |
| Toast | Ink capsule with surface-coloured text, shadow black 25%, 12 pt radius, 8 pt down | Ink rounded rectangle, same text colour |
| Reduce Transparency | Opaque `surface` replaces the material | Already opaque |
| Increase Contrast | Hairlines thicken to 1.5 pt | Browser-provided |

There are three elevations only: the glass, a sheet over the glass (with a scrim), and a toast over everything. Nothing inside the glass casts a shadow except the segmented control's highlight (black 8–14%, 1 pt) and the switch knob (black 25%, 1.5 pt).

## Shape

| Element | Radius |
|---|---|
| Glass pane | 13 pt, continuous corners |
| Sheet | 12 pt |
| Tinted block, plan card | 10 pt |
| Ask field, scope box | 9 pt |
| Rows, segmented track | 8 pt |
| Buttons | 7 pt |
| Segmented highlight | 6 pt |
| Switch, pills, dots | Fully rounded |

Corners get smaller as elements nest, so the inner radius never exceeds the outer one minus its inset.

## Type

SF Pro only (the system face; `-apple-system` in Chrome). No second family, no monospace for labels.

| Size | Weight | Role |
|---|---|---|
| 16 | Medium | Read-backs (a routine said back in plain words) |
| 15 | Semibold | Editable titles (a routine's name) |
| 14 | Semibold | Offers ("Open client.ts"), sheet titles |
| 13 | Semibold | View titles, headers |
| 13 | Medium / Regular | Rows, setting titles / list items |
| 12 | Medium | Buttons |
| 12 | Regular | Body, reasons |
| 11 | Regular / Medium | Status lines, secondary text / section labels |
| 10 | Regular, tabular figures | Counts inside step markers |

Studio tools in Focus use 17 pt semibold for their heading. Everything is sentence case. No all-caps, no tracking, no slogans. Counts use tabular figures.

## Spacing and size

A 4-point grid: 4, 8, 12, 16, 24, 32. Inside the glass, content sits 14–16 pt from the edge; rows are inset 6 pt with 10 pt internal padding.

| Element | Size |
|---|---|
| Header | 52 pt tall |
| View header (back and title) | 44 pt |
| Navigation row | at least 36 pt |
| Button | 26 pt tall, 12 pt horizontal padding |
| Switch | 32 × 20, knob 16 |
| Icon button | 28 × 28 |
| Enso in a header | 24 pt; in the menu bar 18; in the Chrome toolbar 16–128 |
| Minimum hit target | 26 pt |

## Surfaces and room

Room grows with the work. Growth is animated from the anchored corner (the menu-bar mark on the Mac, the toolbar on Chrome).

| Surface | Size |
|---|---|
| Mac panel, Now | 380 wide; height fits the content between 300 and 560 |
| Mac panel, other views | 380 × 560 |
| With "Why?" open | 380 + 280 wide, at least 420 tall |
| Goals or a running routine | 640 × 560 |
| Focus | The screen's visible frame inset by 12, with a 220 sidebar |
| Chrome popup | 340 wide |
| Chrome while recording | 600 wide (340 + a 260 steps column) |
| Butler bar | 720 wide, 56 input, 60 per item |

## The enso

The presence mark is a ring of radius 8.5 in a 24 × 24 box, stroked at 2.3 with round caps, starting at −110°. It has five states, the same on every surface.

| State | Arc drawn | Colour | Dot | Motion |
|---|---|---|---|---|
| Listening | 74% | Idle (ink 42%) | No | None |
| Noticed (Mac) | 90% | Ink 2 | No | One turn every 1.6 s |
| Offering | 100% | Enso | Yes (radius 2.6) | One expanding pulse ring (scale 1 to 1.9, fading from 70%, 1.4 s), then still |
| Recording | 100% | Record | Yes | Breathes: opacity 1 to about 0.55 every 2.4 s |
| Paused | 58% | Amber | No | None |
| Not connected (Chrome) | Full ring, dashed (3 on, 5 off) | Idle | No | None |

Arc length and colour change with the move spring. The menu-bar and toolbar versions are templates (tinted by the system) except when offering, which is drawn in enso.

## Motion

Two springs and one fallback. Nothing else animates.

| Name | Response | Damping fraction | Motion (Chrome) | CSS | Use |
|---|---|---|---|---|---|
| Move | 0.35 s | 0.82 | stiffness 322, damping 29.4, mass 1 | `--motion-spring`, 612 ms `linear()` | Views, width, columns, sheets, arc length |
| Pop | 0.30 s | 0.62 | stiffness 439, damping 26.0, mass 1 | `--motion-pop`, 525 ms `linear()` | Presses, switches, segmented highlight, toasts, dots |
| Reduce Motion | — | — | 0.12 s ease | Transitions set to 0 | Every transition becomes a crossfade; the enso keeps its shape and stops moving |

Direction carries meaning:
- **Deeper** slides in from the trailing edge; the old view drifts 80 pt toward the leading edge and fades.
- **Back** is the mirror image.
- **Decisions** rise from the bottom as a sheet over a scrim.
- **More room** widens the surface from its anchored corner.
- **Presses** scale to 0.96 and spring back.
- **Toasts** rise 16 pt and fade in; they leave after 2.8 s (Chrome) or 4.2 s (Mac).
- **New steps** rise 6 pt and fade in, one at a time.

No content animates simply because it loaded.

## Components

| Component | Anatomy | Behaviour |
|---|---|---|
| Header | Enso (24), "Butler" 13 semibold, status 11 ink 2 | Status is a live region. On the Mac, pause and Focus icon buttons sit on the right. |
| View header | Back button (enso text, chevron, the parent's name), title 13 semibold | ⌘[ goes back. |
| Navigation row | Optional 16 pt icon, label 13, count 11 tabular, chevron at 70% | Hover tint; selected rows use the enso tint. |
| Offer block | Enso tint; title 14 semibold; reason 12 ink 2 with "Why?" link; Open (primary) and Not now (ghost) | Return opens; Escape closes the surface without declining. |
| Toggle row | Title 13 medium, consequence 11 ink 2, switch on the right | The whole row is the target in Chrome. |
| Switch | 32 × 20 track, ink 16% off, enso on; white 16 knob | Pop spring; reports On or Off. |
| Buttons | Primary (enso fill), ghost (clear, hover tint), danger (red fill), danger text, record, record text, link | 26 tall, radius 7, scale 0.96 on press. |
| Segmented control | Hover-tinted 30 tall track, raised 6-radius highlight | Highlight slides with the pop spring; arrow keys move it. |
| Tinted block | 10 radius, 12 × 14 padding, enso, record or quiet tint | One subject per block. |
| Sheet | Title 14, message 12 ink 2, named cancel (ghost) and confirm (primary or danger) | Scrim click or Escape cancels; Return confirms. |
| Toast | One short past-tense sentence, optional Undo | Announced to VoiceOver; ⌘Z undoes on the Mac. |
| Evidence dots | 12 pt rings, filled for "went there next", open for anything else | Fill one by one, 70 ms apart; label says "5 of your last 6 moves". |
| Steps column | Record tint, numbered 16 pt record circles, step text 12 | Each step rises in as it is captured. |
| Empty state | Title 13 semibold, one sentence, one primary action | Says what's missing and what to do. |

## Keyboard

| Key | Does |
|---|---|
| ⌥Space | Opens the Mac panel (or offers help with selected text) |
| ⌘⇧Space, or Control twice if turned on | Opens the Butler bar |
| ⌃⇧B | Opens the Chrome popup |
| Return | The primary action in view |
| Escape | Steps back one layer: sheet, then "Why?", then the surface |
| ⌘[ | Back |
| ⌘Y | "Why?" on an offer |
| ⌘1 to ⌘5 | Butler's places in Focus |
| ⌃⌘F | Focus on or off |
| ⌘K | Chrome popup settings |
| Arrow keys | Move within the segmented control and settings lists |

## Words

- Sentence case. Plain verbs. Name things by what the person sees.
- An offer is an action plus its object ("Open client.ts"), with its reason beside it.
- An action keeps its name through the flow: "Forget routine" leads to "Forgot 'Morning triage'".
- Status lines say what Butler is doing now ("Listening on GitHub", "Recording, 3 steps", "Paused. Nothing is observed.").
- Empty states and errors give direction, never apology.

## Changing the system

1. Change `shared/design/tokens.json` or `shared/copy/strings.json`, regenerate, and commit the generated files with it.
2. Use the existing components before adding one; a new component belongs in `UI/Glass/` or `src/popup/` and must use the two springs and the derived colours.
3. Render both surfaces in light and dark: `BUTLER_GLASS_SNAPSHOTS=<dir> swift test --filter GlassSnapshot` in `core/macos`, `BUTLER_SCREENSHOTS=<dir> bun run test:e2e` in `core/chrome/workflow-mirror`.
4. Check the change against the principles in [`docs/uiux-recommendations.md`](../docs/uiux-recommendations.md).
