/**
 * Generates platform theme files from shared/design/tokens.json.
 *
 *   bun shared/design/generate.ts           write both files
 *   bun shared/design/generate.ts --check   exit 1 if either file is stale (CI)
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { z } from 'zod';

const HEX_OR_TRANSPARENT = z.union([z.string().regex(/^#[0-9A-F]{6}$/), z.literal('transparent')]);
const PaletteSchema = z.object({
  surface: HEX_OR_TRANSPARENT,
  raised: HEX_OR_TRANSPARENT,
  ink: HEX_OR_TRANSPARENT,
  muted: HEX_OR_TRANSPARENT,
  line: HEX_OR_TRANSPARENT,
  listen: HEX_OR_TRANSPARENT,
  record: HEX_OR_TRANSPARENT,
  onAccent: HEX_OR_TRANSPARENT,
  plate: HEX_OR_TRANSPARENT,
});
const TokensSchema = z.object({
  color: z.object({ light: PaletteSchema, dark: PaletteSchema }),
  radius: z.record(z.string(), z.number().positive()),
  space: z.record(z.string(), z.number().positive()),
  type: z.record(z.string(), z.number().positive()),
  panel: z.record(z.string(), z.number().positive()),
  motion: z.object({ stiffness: z.number().positive(), damping: z.number().positive() }),
});
type Tokens = z.infer<typeof TokensSchema>;
type Palette = z.infer<typeof PaletteSchema>;

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..', '..');
const TOKENS = join(HERE, 'tokens.json');
const CSS_OUT = join(ROOT, 'core/chrome/workflow-mirror/src/ui/theme.generated.css');
const TS_OUT = join(ROOT, 'core/chrome/workflow-mirror/src/ui/tokens.generated.ts');
const SWIFT_OUT = join(ROOT, 'core/macos/Sources/ButlerMacHost/UI/ButlerTheme.generated.swift');
const HEADER = 'Generated from shared/design/tokens.json by shared/design/generate.ts. Do not edit.';

const kebab = (s: string) => s.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);

function cssPalette(p: Palette): string {
  return Object.entries(p)
    .map(([k, v]) => `    --${kebab(k)}: ${v.toLowerCase()};`)
    .join('\n');
}

function css(t: Tokens): string {
  const scale = (prefix: string, rec: Record<string, number>) =>
    Object.entries(rec)
      .map(([k, v]) => `  --${prefix}-${k}: ${v}px;`)
      .join('\n');
  return `/* ${HEADER} */
:root {
${cssPalette(t.color.light).replace(/^ {2}/gm, '')}
  color-scheme: light;
${scale('radius', t.radius)}
${scale('space', t.space)}
${scale('text', t.type)}
}

@media (prefers-color-scheme: dark) {
  :root {
${cssPalette(t.color.dark)}
    color-scheme: dark;
  }
}
`;
}

function ts(t: Tokens): string {
  return `// ${HEADER}
export const TOKENS = ${JSON.stringify(t, null, 2)} as const;
`;
}

function swiftColor(hex: string): string {
  if (hex === 'transparent') return 'NSColor.clear';
  const n = Number.parseInt(hex.slice(1), 16);
  const c = (shift: number) => (((n >> shift) & 0xff) / 255).toFixed(4);
  return `NSColor(srgbRed: ${c(16)}, green: ${c(8)}, blue: ${c(0)}, alpha: 1)`;
}

function swift(t: Tokens): string {
  const colors = (Object.keys(t.color.light) as (keyof Palette)[])
    .map(
      (k) => `    public static let ${k} = Color(nsColor: adaptive(
        light: ${swiftColor(t.color.light[k])},
        dark: ${swiftColor(t.color.dark[k])}
    ))`,
    )
    .join('\n');
  const nums = (name: string, rec: Record<string, number>) =>
    `    public enum ${name} {\n${Object.entries(rec)
      .map(([k, v]) => `        public static let ${k}: CGFloat = ${v}`)
      .join('\n')}\n    }`;
  return `// ${HEADER}
import AppKit
import SwiftUI

public enum ButlerTheme {
${colors}

${nums('Radius', t.radius)}

${nums('Space', t.space)}

${nums('TextSize', t.type)}

${nums('Panel', t.panel)}

    public static let springStiffness: Double = ${t.motion.stiffness}
    public static let springDamping: Double = ${t.motion.damping}

    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark]) == nil ? light : dark
        }
    }
}
`;
}

function main(): void {
  const tokens = TokensSchema.parse(JSON.parse(readFileSync(TOKENS, 'utf8')));
  const outputs: [string, string][] = [
    [CSS_OUT, css(tokens)],
    [TS_OUT, ts(tokens)],
    [SWIFT_OUT, swift(tokens)],
  ];
  const check = process.argv.includes('--check');
  const stale = outputs.filter(([path, body]) => {
    try {
      return readFileSync(path, 'utf8') !== body;
    } catch {
      return true;
    }
  });
  if (check) {
    stale.forEach(([path]) => console.error(`stale: ${relative(ROOT, path)}`));
    process.exit(stale.length > 0 ? 1 : 0);
  }
  outputs.forEach(([path, body]) => writeFileSync(path, body));
  console.log(`tokens: wrote ${outputs.map(([p]) => relative(ROOT, p)).join(', ')}`);
}

main();
