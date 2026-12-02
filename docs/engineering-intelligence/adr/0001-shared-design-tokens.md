# 0001. One token file generates the Chrome and Mac themes

- **Status:** Accepted
- **Date:** 2026-12-02

## Context

The Chrome popup and the Mac app had drifted: the popup used a green palette from the logo with a compact layout, while the Mac console was a 960×680 window of segmented tabs and default AppKit styling. Colours were hard-coded in CSS, in `src/ui/tokens.ts` and in Swift, with nothing keeping them equal.

## Decision

`shared/design/tokens.json` holds colours (light and dark), radii, spacing, type sizes, panel sizes and motion. `shared/design/generate.ts` writes `theme.generated.css` and `tokens.generated.ts` for Chrome and `ButlerTheme.generated.swift` for the Mac. `bun run lint` runs `tokens:check` and fails if any generated file is stale. Both surfaces share one layout: header (mark and status), one list, and a footer with the connection state and **⌘K Actions**.

## Alternatives considered

- **Style Dictionary.** More capable, but a dependency for nine colours and a few scales; a 150-line generator with a Zod-validated input is enough.
- **Asset-catalog colours on the Mac.** Native, but invisible to the Chrome build and impossible to diff in review.

## Consequences

- A palette change is one edit and one command, and cannot ship half-applied.
- Generated files are committed so neither app needs bun or the generator at build time.
- Platform-specific values (the cursor's spring) stay in platform code and are documented as such.
