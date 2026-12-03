# ADR-0025: Opt-in double-Control launcher via a flagsChanged-only global monitor

- **Status:** Accepted (Sunyata, 2026-12-03)
- **Date:** 2026-12-03
- **Deciders:** _pending human review_

## Context

The Butler bar (core/macos/desktop-popup) should open on two quick presses of Control. Carbon RegisterEventHotKey cannot register a modifier-only shortcut, so the only way to see Control taps outside Butler is NSEvent.addGlobalMonitorForEvents. .agents/rules/macos.md and .agents/hooks/macos-guard.py ban global monitors because they need the Accessibility permission and can observe input. Butler already asks for Accessibility for selection assist (Accessibility/), so the permission is not new, but observing input still is.

## Decision

The bar always opens with a Carbon hotkey (default ⌘⇧Space, no permission). Double-Control is an opt-in setting, off by default. When it is on, and only while Accessibility is already granted, one file (desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift) installs a global monitor for .flagsChanged only. It never matches keyDown, keyUp or any other event type, never reads key codes or characters, and keeps no event history beyond the timestamps of the last two Control transitions in memory. Detection is the pure DoubleControlDetector (injected clock): two clean Control taps, each held under 250 ms, within 400 ms, with no other modifier. Butler never prompts for Accessibility from code; the setting links to System Settings. macos-guard.py allows the monitor in that one file, and only with matching: .flagsChanged.

## Consequences

Users who want double-Control grant Accessibility once; everyone else is unaffected. Because keyDown is never observed, a fast double ⌃-chord (for example ⌃C ⌃C) can open the bar; the 250 ms hold limit makes this rare, and Esc closes it without side effects. The guard exception must stay scoped to one path and one event mask; tests in .agents/hooks/tests and DoubleControlDetectorTests keep it true. Turning the setting off removes the monitor immediately.

## Alternatives considered

Double-Control only (rejected: every user would need Accessibility before the bar works). Carbon hotkey only (rejected: loses the requested gesture). CGEvent tap or a keyDown monitor to filter chords (rejected: observes keystrokes, which the surveillance rule forbids).
