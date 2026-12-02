# ADR-0001: One token file generates the Chrome and Mac themes

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The Chrome popup and the Mac app had drifted: the popup used a green palette from the logo with a compact layout, while the Mac console was a 960×680 window of segmented tabs and default AppKit styling. Two branches then built token pipelines independently (a TypeScript generator here, `build_tokens.py` on `develop`) with the same palette; the reconciliation kept one.

## Decision

`shared/design/tokens.json` holds colours (light and dark, each with a role and meaning), spacing, radii, type sizes, motion, component sizes, and WCAG contrast pairs. `shared/design/build_tokens.py` writes `tokens.generated.css` and `tokens.generated.ts` for Chrome and `UI/Generated/DesignTokens.swift` for the Mac, and fails if any contrast pair falls below its minimum. `bun run lint` runs `tokens:check` and fails if a generated file is stale.

Each surface adds a thin alias layer, never values: `style.css` maps `--ink`, `--muted`, `--listen`, `--plate` onto the generated variables, and on the Mac `ButlerStyle` and `UI/Components/ButlerPrimitives.swift` build every control from `DesignTokens`. Both surfaces share one layout: header (mark and status), one list, and a footer with the connection state and **⌘K Actions**.

## Alternatives considered

- **Style Dictionary.** More capable, but a dependency for a dozen colours and a few scales.
- **Asset-catalog colours on the Mac.** Native, but invisible to the Chrome build and impossible to diff in review.
- **Keep both generators.** Same palette today, guaranteed drift tomorrow. `build_tokens.py` won because it already checked contrast.

## Consequences

- A palette change is one edit and one command, and cannot ship half-applied or below contrast.
- Generated files are committed, so neither app needs Python at build time.
- Platform-specific values (the cursor's follow spring) stay in platform code and are documented there.
