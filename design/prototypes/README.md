# Glass & Enso prototypes

The approved design boards the shipped Mac panel, Chrome popup and Butler bar were built from (approved 3 December 2026). They are kept as the visual source of truth; where shipped code and a board differ, [`../design-system.md`](../design-system.md) records what ships and why.

| Board | What it shows |
|---|---|
| `Main.dc.html` | The Mac menu-bar panel as a live prototype: the offer, "Why?", Routines, teaching, Goals, From Chrome, Privacy, sheets, toasts and Focus |
| `Chrome.dc.html` | The Chrome popup on the same system, including the recording column |
| `System.dc.html` | Tokens, the enso's states, the two springs and how room grows |
| `QuickBar.dc.html` | The Butler bar, opened with ⌘⇧Space or Control twice |
| `canvas.json` | How the boards are laid out on the design canvas, with the walkthrough notes |

The boards are written for the design canvas runtime (`<x-dc>` components with a `support.js` loader), so they do not render as standalone web pages. Read the `<style>` blocks for exact values, and the `renderVals` scripts for the interaction logic each board demonstrates.
