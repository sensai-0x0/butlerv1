# AGENTS.md: `core/macos/desktop-popup`

The Butler bar: a fixed-width glass command bar that opens over any app and closes without leaving a trace. It is the SwiftPM target `ButlerQuickBar` (declared in `core/macos/Package.swift`), with its tests in `ButlerQuickBarTests`. This file takes precedence over `core/macos/AGENTS.md` for this directory.

## What it is for

- **One timely item, never a list.** Priority: paused, then Butler's next-step candidate or an offered routine, then a goal decision, then the one-time learning prompt. "Not now" hides an item for the session and the bar shrinks to fit what is left.
- **Typed text is a command filter over Butler's own actions**, such as pause, routines, goals, privacy, settings, or open app. "Ask in Butler" is always last, and it only pre-fills Ask: nothing is sent from the bar.
- **Keyboard first.** Return runs, ↑↓ step through matches, Tab shows why, ⌘. is Not now, ⌘O opens the full app (it has a tooltip), and Esc closes without dismissing or teaching anything.
- **Size.** It is `quickBarWidth` wide and only as tall as its content: `quickBarInputHeight`, plus `quickBarItemHeight` when there is a row. Everything comes from `shared/design/tokens.json`.

## Boundaries

- `Core/` is platform-free. `QuickBarPlanner` is pure, and `QuickBarModel` takes intents in and out. Neither reads stores.
- The host (`Sources/ButlerMacHost/QuickBar/`, `App/ButlerAppDelegate+QuickBar.swift`) builds `QuickBarContext` from live state and carries out every `QuickBarIntent` through the same paths as the menu and the panel. The bar itself never opens files, runs tools, or writes.
- Strings come from `shared/copy/strings.json` (`quickbar.*`), and the theme comes from `DesignTokens` via `QuickBarTheme.butler`. Don't hardcode either.

## The one permission exception (ADR-0025)

- The bar always opens with a Carbon hotkey (default ⌘⇧Space, slot 2 in `CarbonHotkeyManager`). This needs no permission.
- Double-Control is opt-in and off by default. Only `Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift` may install a global monitor, and only `matching: .flagsChanged`. `macos-guard.py` enforces the path and the mask. Never add `keyDown`, key codes, characters, event storage, or a second global monitor anywhere.
- It runs only when Accessibility is already granted. Never prompt for it from code: link to System Settings.

## Verify

```sh
swift test --filter "ButlerQuickBarTests|QuickBarPreferencesTests|QuickBarHotkeyOrderTests|QuickBarContextBuilderTests"   # in core/macos
python3 -m unittest discover -s .agents/hooks/tests                                                                         # from the repo root
python3 .agents/hooks/macos-guard.py --scan core/macos
```

To review the design with sample data in a DEBUG build, launch with `BUTLER_QUICKBAR_FIXTURE=1`.
