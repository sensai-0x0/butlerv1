# ADR-0007: Both surfaces use the system font

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The popup bundled Schibsted Grotesk; the Mac app used SF Pro. Matching them meant either bundling a web font into the Mac app or using the system face in Chrome. The UI/UX spec (`docs/butler-uiux.md`) asks for the system font so Butler feels native, and the brief asked for a familiar, Raycast-like feel.

## Decision

Use `system-ui` in Chrome (SF Pro on macOS) and the system font in SwiftUI. Butler's identity is carried by the palette, the enso mark and the bead thread, not by a typeface. Counts use tabular figures.

## Alternatives considered

- **Bundle Schibsted Grotesk in both.** A distinctive voice, but a font file in each app, license tracking, and a face that reads as a web page inside a native panel.

## Consequences

- One less dependency in the extension (`@fontsource-variable/schibsted-grotesk` removed).
- On Windows and Linux, Chrome falls back to the platform's UI font, which is acceptable for a Mac-first product.
