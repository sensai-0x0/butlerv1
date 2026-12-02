# Butler design system

Butler uses one semantic design language across macOS and Chrome, adapted to each platform rather than forced into identical layouts. The product should feel like a **quiet instrument**: calm warm surfaces, enso-green actions, explicit approval states, precise technical metadata, and motion that explains causality.

## Source of truth

Edit `shared/design/tokens.json`, then regenerate and verify both platforms:

```bash
python3 shared/design/build_tokens.py
python3 shared/design/build_tokens.py --check
```

The generator writes:

- macOS: `core/macos/Sources/ButlerMacHost/UI/Generated/DesignTokens.swift`
- Chrome CSS: `core/chrome/workflow-mirror/src/ui/tokens.generated.css`
- Chrome runtime tokens: `core/chrome/workflow-mirror/src/ui/tokens.generated.ts`

Never edit generated files. The generator also checks the configured light/dark contrast pairs.

## Semantic vocabulary

| Purpose | macOS | Chrome |
| --- | --- | --- |
| Action | `Button(...).butlerButton(...)` | `<Button variant=...>` |
| Async action | `ButlerAsyncButton` | `Button loading` |
| Icon action + tooltip | `ButlerIconButton` + native `.help` | `IconButton` + `Tooltip` |
| Content surface | `ButlerCard` | `Card` |
| State | `ButlerStatusPill` | `StatusPill` |
| Empty state | `ButlerEmptyState` | Compose with `Card` |
| Keyboard hint | `ButlerKeyHint` | `KeyHint` |
| Navigation selection | `ButlerSidebarItem`, `PanelTabButton` | Semantic buttons and `aria-pressed`/selected state |

Use `ButlerStyle` for SwiftUI font and color access. Use generated CSS custom properties for Chrome colors, type, spacing, radii, control sizes, and motion.

## Platform adaptations

### macOS

- The full studio uses a native sidebar and a guided **Source → Plan → Review** workflow.
- The compact panel stays command-first and progressively discloses context, observation details, history, and advanced settings.
- SF symbols, native focus behavior, `NSPanel`, native menus, and `.help` tooltips preserve macOS conventions.
- Approval and destructive actions remain explicit. Escape closes previews without dismissing the underlying suggestion.

### Chrome

- The popup stays compact and uses the same semantic colors, spacing, radii, control sizes, and durations.
- Motion uses the generated `TRANSITION` presets from `ui/tokens.ts`.
- Tooltips are delayed for pointers, immediate for keyboard focus, hoverable, and dismissible with Escape. Edge-aligned tooltips avoid clipping inside the popup.
- Controls retain MV3 constraints and WCAG target sizes. No primitive touches host-page DOM.

## Motion and accessibility

- `fast` (120 ms): hover, press, focus, and small state changes.
- `base` (160 ms): cards, result changes, and workflow-stage transitions.
- `panel` (200 ms): panel entrance.
- Do not add shakes, attention-seeking loops, or unrelated springs. Continuous pointer tracking is the only spring exception.
- Every essential state remains available with reduced motion. macOS also respects reduced transparency and increased contrast.
- Use icon + text for state; never rely on color alone.
- Keep keyboard labels, visible focus, loading announcements, and recovery actions intact.

## Visual review checklist

Review both light and dark appearance at minimum and maximum supported sizes. Verify:

1. Source, plan, and review each present one obvious next action.
2. Empty, loading, error, disabled, awaiting-approval, success, and paused states remain legible.
3. Keyboard-only navigation reaches every action; Escape preserves candidates.
4. Citations and advanced diagnostics are available without dominating the default view.
5. No unapproved write, new browser permission, host-page wrapper, focus theft, or passive capture is introduced.
