# Glass & Enso: a style brief for reproducing it elsewhere

For an agent or designer who needs to capture Butler's look and feel in a different setting: a web app, an Android surface, a terminal UI, a watch face. It explains the style in transferable terms and gives the numbers that make it recognisable. The full token reference is [`design-system.md`](design-system.md).

## The style in one paragraph

A **low-chroma, translucent utility surface** in the macOS menu-extra idiom: a single frosted pane (background-blur vibrancy with a specular rim and hairline edge) sitting over the user's own content, holding a calm, **monochromatic sage palette** in which saturated colour appears only as **semantic signal**. Hierarchy comes from **type weight, tint and spacing**, not from boxes or shadows. Navigation is a **push/pop stack** with direction-aware slide transitions; decisions are **modal sheets**; confirmations are **ephemeral toasts with undo**. All motion is **spring-based** (two slightly underdamped springs, no easing curves), and the only ambient animation in the whole product is a **brush-stroke ring (an enso)** that changes its arc, colour and rhythm to show what the software is doing. The feel is *liquid* because surfaces **resize continuously with their content** and every transition has physical momentum and a tiny overshoot, not because anything wobbles.

## What "liquid" means here, and what it does not

Use the word carefully, because it has a specific meaning in Apple's 2025 design language.

| This style is | This style is not |
|---|---|
| **Frosted glass / vibrancy**: a Gaussian backdrop blur with saturation boost and a translucent tint, like macOS `NSVisualEffectView` popover material or CSS `backdrop-filter: blur() saturate()` | Apple's **Liquid Glass**: real-time refraction and lensing, specular highlights that track motion, edges that bend the content behind them |
| **Fluid layout**: the pane's width and height spring to fit what it holds; views push and pop with momentum | Morphing blobs, gooey metaballs, or shapes that merge and split |
| **Physical motion**: springs with response and damping, slight overshoot, velocity-preserving | Long decorative easing, parallax, or animation that plays on load |
| **Material honesty**: one material, one rim, one shadow | Glassmorphism kits with stacked translucent cards, coloured glows and gradient borders |

If the target platform offers Liquid Glass natively (iOS and macOS 26 `glassEffect`), it can stand in for the material layer, but keep the restraint: one pane, no nested glass, no tinted glass for decoration.

## Vocabulary

| Term | Meaning in this system |
|---|---|
| **Material / vibrancy** | The blurred, desaturation-corrected backdrop sampled from behind the window; content inside it gets more legibility as the background changes. |
| **Specular rim** | A 0.5 pt inner stroke in white (60% light, 12% dark) that catches light on the pane's edge and separates glass from background without a border. |
| **Hairline** | A 0.5–1 pt stroke at 10% of the ink colour. The only divider. |
| **Ink / ink 2** | Primary and secondary text colours: a green-black and a sage grey, never pure black or neutral grey. |
| **Tint** | A low-alpha wash of a signal colour (enso 14%, record 10%) used as a block background to group one subject. |
| **Signal colour** | A hue that carries meaning: enso green (on, yes, offer), record red (teaching), amber (paused), danger red (deletion). |
| **Chromatic restraint** | At rest the UI is close to colourless; colour appears only when there is something to act on. |
| **Continuous corners** | Squircle-like superellipse corners (SwiftUI `.continuous`), not circular arcs. |
| **Concentric radii** | Nested radii shrink by the inset so curves stay parallel: pane 13, block 10, field 9, row 8, button 7, highlight 6. |
| **Push / pop navigation** | A stack: deeper views slide in from the trailing edge, back reverses it. |
| **Sheet** | A modal decision that rises from the bottom edge over a scrim, with a named cancel. |
| **Toast** | A transient, non-modal confirmation in the past tense, optionally with Undo. |
| **Progressive disclosure** | The reason sits beside the offer; the evidence is one click away ("Why?") in an inspector column. |
| **Inspector** | A secondary column that widens the pane rather than covering content. |
| **Spring (response, damping fraction)** | Apple's parameterisation: response is the period of the undamped oscillation; damping fraction 1 is critical, below 1 overshoots. |
| **Reduce Motion fallback** | Every spring becomes a 120 ms crossfade; shapes keep their meaning without movement. |
| **Presence mark** | The enso: an always-visible status glyph whose arc length, colour and rhythm encode state. |

## The recipe

### 1. Palette

Start from a sage-tinted neutral ramp rather than a grey one: every neutral carries a little green.

```
ink        #1C231F  /  #E9EEEA   (light / dark)
ink 2      #56615A  /  #A3AFA7
surface    #F7F8F7  /  #17201B
raised     #FFFFFF  /  #212C26
enso       #4A6656  /  #8FB09B   on, yes, offer
record     #B5412F  /  #E2705B   recording only
amber      #A35A00  /  #F0A44B   paused only
danger     #B3261E  /  #F2786C   deletion only
```

Derive, don't add: hairline = ink 10%, hover = ink 6%, idle = ink 42%, enso tint = enso 14%, record tint = record 10%, scrim = black 18%. Check WCAG contrast: 4.5:1 for text, 3:1 for signal colours on surface.

### 2. Material

**Web (CSS):**
```css
.pane {
  border-radius: 13px;
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  backdrop-filter: blur(34px) saturate(180%);
  box-shadow:
    inset 0 0 0 0.5px rgb(255 255 255 / 0.6),   /* specular rim (0.12 in dark) */
    0 0 0 0.5px rgb(0 0 0 / 0.16),              /* hairline edge (0.5 in dark) */
    0 18px 60px rgb(0 0 0 / 0.28);              /* ambient + key shadow */
}
@media (prefers-reduced-transparency: reduce) {
  .pane { background: var(--surface); backdrop-filter: none; }
}
```

**SwiftUI / AppKit:** `NSVisualEffectView` with `.popover` material and `.behindWindow` blending, then a surface wash at 45% (light) or 35% (dark), an inner `strokeBorder` of white 0.5 pt, an outer `stroke` of black 0.5 pt, and `.shadow(color: .black.opacity(0.28), radius: 30, y: 18)`. Honour `accessibilityReduceTransparency` with an opaque fill.

**Jetpack Compose:** `Modifier.blur` cannot sample behind a window, so use `RenderEffect` on API 31+ or fall back to an opaque `surface` with the rim and hairline drawn by `border`. Prefer the opaque fallback over a fake blur.

**Where blur is impossible** (Chrome extension popups, terminals, e-ink): use the opaque surface and keep everything else. The style survives without blur; it does not survive without the restraint.

### 3. Type

One family, the platform's own UI face (SF Pro, Roboto, Segoe UI Variable, Inter as a web fallback). A compact scale of 16, 14, 13, 12, 11, 10. Weight does the work: semibold for titles and offers, medium for row titles and buttons, regular for body. Sentence case everywhere; no all-caps eyebrows, no letter-spacing, tabular figures for counts.

### 4. Layout

- A 4-point grid; content inset 14–16 from the pane's edge.
- A 52-point header: the presence mark, the product name, and a one-line live status.
- Lists as borderless rows (36 points minimum) with a hover tint, a quiet count and a chevron. No card per row.
- One tinted block per subject (the offer, this site, the recording). Never stack tinted blocks for decoration.
- The pane hugs its content. Empty space inside a floating surface is a defect.
- Room grows with the task: a narrow resting width, a wider width for focused work, a full-screen mode for deep work. Animate width and height from the anchored corner.

### 5. Motion

Two springs. Translate them to the target platform rather than approximating them with easing curves.

| Spring | Response | Damping | Stiffness / damping (mass 1) | Use |
|---|---|---|---|---|
| Move | 0.35 s | 0.82 | k ≈ 322, c ≈ 29.4 | Push and pop, resize, sheets, inspector, arc length |
| Pop | 0.30 s | 0.62 | k ≈ 439, c ≈ 26.0 | Presses (scale 0.96), switch knob, segmented highlight, toasts |

Conversion: ω = 2π / response, k = ω², c = 2 · ζ · ω. In CSS, sample the spring into a `linear()` easing (about 612 ms for move, 525 ms for pop); in Motion or Framer use `type: 'spring'` with k and c; in Compose use `spring(dampingRatio, stiffness)`; in SwiftUI use `.spring(response:dampingFraction:)` directly.

Choreography rules:
- The outgoing view drifts 80 points toward the leading edge and fades; the incoming view slides in from the trailing edge. Back is the mirror image. Decide the direction **before** the outgoing view is removed, or its exit will run the wrong way.
- Sheets rise from the bottom; toasts rise 16 points; list items that arrive in real time rise 6 points.
- Nothing animates on load. Nothing loops except the presence mark.

### 6. The presence mark

A ring of radius 8.5 in a 24 × 24 box, stroke 2.3, round caps, starting at −110°, drawn with a dash so the arc can animate:

```svg
<circle cx="12" cy="12" r="8.5" pathLength="100" fill="none"
        stroke-width="2.3" stroke-linecap="round"
        stroke-dasharray="74 100" transform="rotate(-110 12 12)"/>
```

| State | Dash | Colour | Extra |
|---|---|---|---|
| Listening | 74 100 | ink 42% | — |
| Noticed | 90 100 | ink 2 | one turn per 1.6 s |
| Offering | 100 100 | enso | centre dot r 2.6; one pulse ring scaling 1 to 1.9 while fading from 0.7 over 1.4 s |
| Recording | 100 100 | record | centre dot; opacity breathes to 0.55 on a 2.4 s cycle |
| Paused | 58 100 | amber | — |
| Disconnected | 3 5 (dashed) | ink 42% | never a partial arc, so it never reads as a spinner |

Animate the dash length and colour with the move spring. Use the same mark in every chrome (menu bar, toolbar, header) at 16–24 points.

### 7. Interaction grammar

- **One offer at a time**, phrased as action plus object, with its reason beside it and the evidence one step away.
- **Accept and decline have different weights**: filled primary versus a ghost button. Escape never declines; it only closes.
- **Ask first only when it matters**: sending data off the device, deleting, changing consent. Use a sheet with plain consequences and a named way out ("Keep off").
- **Undo instead of asking** for anything reversible.
- **Switches** say their consequence underneath ("Stays on this Mac").
- **Keyboard parity**: Return for the primary action, Escape to step back one layer, a back shortcut, and number shortcuts for top-level places.

## Checklist for a faithful port

- [ ] At rest, the screen is nearly colourless and nothing moves except the mark.
- [ ] One material, one rim, one shadow; no nested glass, no glows, no gradients.
- [ ] Neutrals are sage-tinted; signal colours appear only with their meaning.
- [ ] Radii are concentric and corners are continuous.
- [ ] One type family; sentence case; weight carries hierarchy.
- [ ] Every transition uses one of the two springs, and push, pop and sheet directions are correct.
- [ ] The surface fits its content and grows from its anchor.
- [ ] Reduce Motion, Reduce Transparency and Increase Contrast each have a defined fallback.
- [ ] Every string is plain, specific and in the person's terms.

## Anti-patterns

- Glassmorphism kits: stacked translucent cards, coloured backdrop glows, gradient borders.
- Accenting decoration with the signal colours, or using record red for errors.
- Cubic-bezier "ease-in-out" stand-ins for springs, or springs with heavy bounce (damping below 0.6).
- Load-in choreography: staggered fade-and-rise on every section.
- Spinners for states that are not loading; the disconnected mark is dashed for this reason.
- Uppercase tracked eyebrows, slogans as headings, middle-dot metadata chains.
