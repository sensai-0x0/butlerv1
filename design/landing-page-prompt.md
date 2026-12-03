# Prompt: the Butler landing page (for Google AI Studio)

Paste everything below the line into Google AI Studio, and attach these files with it:

- `design/design-system.md`: tokens, materials, type, sizes, the enso's states, the two springs, components
- `design/styles.md`: the style described for reproducing it in a new medium, with a CSS recipe
- `docs/uiux-recommendations.md`: the principles the product is judged by
- Optional: screenshots of the Mac panel and Chrome popup (`GlassSnapshotTests` and `BUTLER_SCREENSHOTS` renders)

---

## Your role

You are building the public landing page for **Butler**, as the design lead of a studio that is hired precisely because its work never looks templated. The client has a finished, distinctive design system called **Glass & Enso**, attached as `design-system.md` and `styles.md`. Your job is not to invent a look. It is to **extend that system faithfully to a web page** and to explain the product in its own quiet voice.

Read all attached files before writing any code. Where this prompt and the attached files disagree, the attached files win.

## What Butler is

Butler is a "Grammarly for workflows". It notices the workflows a person repeats across their tools (an editor, a browser, documents, AI chats) and offers the right next step at the right moment: a quiet cue, a reason on request, and an explicit choice before anything happens.

It ships as two surfaces that share one design system:

- **Butler for Mac:** a menu-bar app. A small enso ring sits in the menu bar. Clicking it drops a 380-point pane of glass that shows one suggestion at a time ("Open client.ts / You usually go there after saving orders.ts / Why?"), the routines Butler has learned, goals, what Chrome sent, and privacy controls. A Focus mode fills the screen for deeper work.
- **Butler for Chrome:** a browser extension that listens only on sites the person allows, records a workflow when asked ("Building"), and sends it to the Mac for review. It never reads page content or addresses.

What Butler promises, and the page must say plainly:

- **It only offers.** It never acts without a yes. Accepting and declining are always one click.
- **Learning is off until you turn it on**, and it stays on your Mac. Turning it off deletes what was learned.
- **It never reads what's inside your files or pages.** It learns from which file or page you went to next.
- **Cloud models are off by default** and send only a request you make, when you choose to turn them on.
- **One suggestion at a time**, with the reason beside it and the evidence one click away.

Audience: people who work across many tools all day (developers, designers, operators, researchers) and who distrust software that watches them. The page's primary job: make that person feel the calm of the product in ten seconds, then trust it enough to try it.

## The one thing to get right: no generics

The client has rejected work that felt generic. Treat every default below as forbidden unless the attached system explicitly calls for it.

### Visual defaults to avoid

- A hero with a giant headline, a gradient blob, and two buttons ("Get started" and "Learn more").
- A big-number stats row ("10x faster", "50,000 users"). Butler has no such numbers, and **you must not invent any**.
- A three-column feature grid of identical rounded cards with icons, each with the same soft shadow.
- Glassmorphism kits: stacked translucent cards, coloured glows, gradient borders, frosted cards floating over a purple-blue mesh gradient. Glass & Enso has **one** pane of glass and nothing else is glass.
- Purple, blue or neon gradients; a near-black background with one acid accent; a warm cream background with a serif display and terracotta accent; a newspaper layout with hairlines everywhere.
- Tracked, all-caps eyebrow labels above headings; "A · B · C" middle-dot strings; "Feature — description" em-dash labels; a "→" appended to buttons and links.
- Numbered section markers (01 / 02 / 03) unless the content really is a sequence.
- Fade-and-slide-up on every section as it scrolls in, hover lift on every card, parallax, cursor trails, particle fields, auto-playing carousels.
- Stock illustrations, 3D blobs, abstract "AI" imagery, sparkle icons standing for intelligence, robot or butler mascots, a bow tie.
- Emoji as icons.

### Content defaults to avoid

- Invented testimonials, logos, user counts, ratings, press quotes or pricing. There are none. If a section would need them, leave the section out.
- Buzzwords: "AI-powered", "supercharge", "unlock", "seamless", "effortless", "revolutionize", "next-generation", "your AI assistant", "10x".
- Questions as headlines ("Tired of repetitive work?"), exclamation marks, and slogan headings that say nothing.
- FAQ accordions full of filler, and a footer of placeholder links.
- Claims the product does not make: it does not automate tasks on its own, does not run in the background on your behalf, does not read your screen, and does not send data to the cloud by default.

## What to do instead: build from the system

### Palette and material

Use the tokens in `design-system.md` exactly: the sage-tinted neutrals (ink `#1C231F`, ink 2 `#56615A`, surface `#F7F8F7`, raised `#FFFFFF`, and their dark pairs) and the signal colours, used **only** for what they mean. Enso green `#4A6656` / `#8FB09B` means on, yes or an offer. Record red means recording. Amber means paused. Danger red means deletion.

At rest the page should be close to colourless. Colour appears where something is offered or switched on, the same as in the product. Support light and dark with `prefers-color-scheme`, using the token pairs.

The only glass on the page is a rendering of the actual Butler pane, built with the CSS recipe in `styles.md` (blur 34 px, saturate 180%, a 0.5 px white specular rim, a 0.5 px hairline edge, one shadow). Place it over a soft sage backdrop like the design canvas (radial washes of `#2E483A`, `#C8D6CD` and `#6E8A79` over `#9FAFA5`), so the blur has something to sample.

### Type

One family: the system UI face (`-apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", system-ui, sans-serif`). Use the product's compact scale for anything inside the product rendering (16, 14, 13, 12, 11). For the page itself, extend it upward with intent, for example 44 to 56 px semibold for the single headline, tight but not negative-tracked beyond −0.02em. Use weight, not colour, for hierarchy. Sentence case everywhere. Lines shorter than 70 characters.

### Motion

Use only the two springs from the system. Move (response 0.35 s, damping 0.82) is for anything that slides, widens or rises. Pop (response 0.30 s, damping 0.62) is for presses and switches. In CSS use the `linear()` curves: about 612 ms for move and 525 ms for pop. `styles.md` explains how to derive them. The only thing that moves without being touched is the enso. Honour `prefers-reduced-motion` with 120 ms crossfades and a still enso.

### The hero: the product itself, live

Open with the most characteristic thing in Butler's world: **the moment an offer arrives**. Build the hero as a small, interactive, code-built (not screenshot) rendering of the Mac menu bar and the glass pane:

1. The enso sits in a mock menu bar, listening (an open grey ring at 74%).
2. On load it plays once, and once only: the ring closes, turns enso green, pulses a single time, and the pane drops from it showing "Open client.ts", "You usually go there after saving orders.ts", "Why?", and Open / Not now.
3. Visitors can click **Why?** to widen the pane by 280 px and reveal the evidence (five filled dots and one open, "5 of 6"). They can click **Not now** to see the pane settle back to quiet: "Okay. Nothing more for this save." They can press the pause control to watch the ring open to a wide amber gap.
4. Beside it, one plain headline and one sentence. The headline is a statement in the product's voice, not a slogan. Directions to explore (rewrite in your own words, keep it plain): "It notices what you do next, and offers it." / "Your next step, offered once." The sentence names the promise: one suggestion at a time, a reason when you ask, nothing happens without a yes.
5. One primary call to action, in enso green, that says exactly what it does: "Get Butler for Mac". Link it to `#download` and leave a visible HTML comment that the real URL is still to come. A ghost-style secondary link may say "Add to Chrome", linked to `#chrome` with the same comment.

### Sections after the hero

Each section uses a real product surface, rebuilt in code from the system, rather than an illustration. Keep the count small (three or four). Lay them out with varied rhythm (alternating alignment, a full-width moment), not as a stack of identical blocks. Suggested subjects, all true of the product:

- **It asks before it learns.** Show the "Learn my usual next file" switch with its consequence underneath ("Stays on this Mac"). Toggling it off raises the product's real sheet: "Turn off learning? Butler stops learning and deletes the habits it learned on this Mac."
- **Chrome, but only where you say.** The Chrome popup at 340 px with the enso header ("Listening on GitHub"), the Listening/Building segmented control, and the "Allowed. Butler notes the steps you take here, never page content or addresses." block. Switching to Building widens it to 600 px and steps rise into the red-tinted column.
- **Room grows with the work.** One pane that springs from 380 to 640 px to full width as the task deepens: Now, a goal, Focus. This is the page's one full-width moment.
- **What it never does.** A plain, specific list in the product's voice: never reads your files or pages; never acts without a yes; never sends anything to the cloud unless you turn that on; never trains on its own actions. This is the trust section. Make it typographic and calm, not a grid of icon cards.

### Words

Follow the writing rules in `uiux-recommendations.md`: sentence case, plain verbs, name things by what people see, an action keeps its name through the flow, no apologies, no hype. Every sentence must be true of the product as described in the attached files. When unsure, say less.

## Technical requirements

- A single responsive page. Plain HTML, CSS and a small amount of vanilla JavaScript, or React with TypeScript if you prefer it. No UI kit (no Tailwind component libraries, Material or Bootstrap themes).
- CSS custom properties named after the tokens (`--ink`, `--ink-2`, `--surface`, `--raised`, `--enso`, `--record`, `--amber`, `--danger`, `--on-enso`), with light and dark values.
- The enso as inline SVG with `pathLength="100"` and an animated `stroke-dasharray`, exactly as specified in `styles.md`.
- Accessibility: semantic landmarks, one `h1`, visible focus rings in enso green (2 px, 2 px offset), every interactive demo operable by keyboard, `aria-live` for the demo's status line, switches with `role="switch"` and `aria-checked`, contrast at 4.5:1 for text. Respect `prefers-reduced-motion` and `prefers-reduced-transparency`.
- Responsive down to 360 px wide. On small screens the hero stacks (headline, then the pane), and the pane keeps its real proportions rather than shrinking its type.
- No external fonts, analytics, trackers or third-party scripts. Butler is a privacy-first product, and its page should behave like one.

## Before you answer, check your work

1. Pick any section and ask: could this appear on any other AI product's page? If yes, rebuild it from Butler's own surfaces.
2. At rest, is the page nearly colourless, with only the enso moving? Does nothing animate merely because it scrolled into view?
3. Is every number, name and claim on the page taken from the attached files? Remove anything invented.
4. Is there exactly one material of glass, and is it the product pane?
5. Do the buttons say what they do, in sentence case, without arrows?
6. Does it work with the keyboard alone, with reduced motion, and in dark mode?

Deliver the complete page, then a short note listing any place where the attached system did not cover something, and the decision you made there.
