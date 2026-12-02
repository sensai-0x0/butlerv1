# Change design tokens

Colours, radii, spacing, type sizes and panel sizes live in `shared/design/tokens.json` ([ADR 0001](../adr/0001-shared-design-tokens.md)).

```sh
# 1. Edit shared/design/tokens.json
cd core/chrome/workflow-mirror
bun run tokens        # writes the CSS, TypeScript and Swift theme files
bun run lint          # fails if any generated file is stale
cd ../../macos && swift build
```

Then take screenshots of both surfaces ([verify.md](verify.md#visual-check-ui-changes)) and check both colour schemes.

## Rules

- Never edit `theme.generated.css`, `tokens.generated.ts` or `ButlerTheme.generated.swift` by hand.
- Colours are `#RRGGBB` or `transparent`; the generator rejects anything else.
- Keep text colours at WCAG AA contrast against `surface` and `raised` in both schemes (`muted` is about 5:1 in light, 7:1 in dark).
- Listen green means following along; record red means building. Don't reuse them for anything else.
- A new token needs a use on both surfaces, or a comment saying why it is single-platform.
