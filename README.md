<p align="center"><img src="public/logo.png" alt="Butler" width="96"></p>

# Butler

> *Quietly one step ahead, without taking over.*

Butler notices the workflows you repeat across your editor, browser, notes and AI tools, and offers the right next step just in time. It shows a quiet cue, gives the reason when you ask, and does nothing until you choose. It is local-first: learning is off by default, and what it learns stays on your Mac.

## How it is built

| Part | Where | What it does |
|---|---|---|
| **Butler for Mac** | [`core/macos/`](core/macos) | Swift menu-bar app. The one authority for planning, memory, consent, credentials and anything that acts. Includes the Butler bar ([`desktop-popup/`](core/macos/desktop-popup)), opened with ⌘⇧Space. |
| **Chrome extension** | [`core/chrome/workflow-mirror/`](core/chrome/workflow-mirror) | WXT + React MV3 extension. A thin surface that captures workflow steps on sites you allow, and mirrors settings from the Mac. |
| **butler-bridge** | [`shared/bridge/`](shared/bridge) | The only link between the two: Native Messaging to a `0600` Unix socket. Versioned envelope, closed payload schemas, shared fixtures. |
| **Intelligence runtime** | [`core/intelligence/`](core/intelligence) | Python sidecar (`butler_runtime`) for model calls. Off by default, behind a separate cloud-inference consent; it proposes, Swift disposes. |
| **Supervisor** | [`core/intelligence/supervisor/`](core/intelligence/supervisor) | Python service (`butler_supervisor`) that observes how Butler's AI performs, reflects and proposes changes. A person approves each one with Touch ID. Off by default. |
| **Models** | [`mlOps/`](mlOps) | Trains the workflow recognizer that ships in the extension. |
| **Engineering intelligence** | [`engineering-intelligence/`](engineering-intelligence) | Dev-time memory for coding agents, kept fully separate from Butler's own memory. |

Shared sources of truth live in [`shared/`](shared): JSON Schemas for every contract, design tokens and UI copy (each generates the Swift and TypeScript versions), and Guided Goals blueprints.

## Principles

- **Reveal, then decide.** Show what would happen before anything changes.
- **Local-first and private.** Learning is opt-in. Logs and telemetry carry shape, never content.
- **Humble by design.** One suggestion at a time; abstain when unsure; never act silently.

## Getting started

Requirements: macOS 14+, Swift 6, [bun](https://bun.sh), [uv](https://docs.astral.sh/uv/), Python 3.12 (3.13 for `engineering-intelligence`), and Node 26.14.0 for the Chrome extension's Vitest and Playwright runs (pinned in `core/chrome/workflow-mirror/.nvmrc`; run `nvm use` there first).

```sh
# Mac app (in core/macos)
swift build && swift test
make app                         # builds and ad-hoc signs .build/Butler.app

# Chrome extension (in core/chrome/workflow-mirror, bun only)
bun install && bun run dev       # dev build with reload; `bun run build` writes .output/chrome-mv3 to load unpacked
bun run lint && bun run typecheck && bun run test && bun run test:e2e

# Python services
cd core/intelligence && uv run pytest -q
cd core/intelligence/supervisor && uv run pytest -q
cd mlOps && uv run pytest -q

# Everything at once, from the repo root
python3 .agents/skills/butler-verify-gate/scripts/run_gate.py --run-tests
```

After changing `shared/design/tokens.json` or `shared/copy/strings.json`, regenerate with `python3 shared/design/build_tokens.py` and `python3 shared/copy/build_copy.py`. Never edit the generated files.

## Repository layout

```
core/            the product: macos/, chrome/, intelligence/ (runtime + supervisor)
shared/          schemas, bridge contract, design tokens, copy, blueprints
docs/            architecture, decisions (ADRs), UX research, runbooks
analysis/        MVP goals, positioning and component designs
mlOps/           workflow-recognizer training
engineering-intelligence/   agent memory and governance (dev-time only)
plugins/         Claude Code plugins (sensai-osint)
.agents/         rules, skills and guard hooks shared by coding agents
```

## Documentation

- [Engineering intelligence and ADRs](docs/engineering-intelligence/README.md): how the system works and why. Decisions live in [`adr/`](docs/engineering-intelligence/adr/README.md).
- [Intelligence runtime](docs/intelligence-runtime/architecture.md) and [Supervisor](docs/supervisor/README.md)
- [Observability](docs/observability.md): logging and monitoring across the four languages
- [UX](docs/butler-uiux.md), [CLAUDE.md](CLAUDE.md) and [AGENTS.md](AGENTS.md) (instructions for coding agents)

## Contributing

Work happens on a branch from `develop`, test-first, with [conventional commits](https://www.conventionalcommits.org/). Branches merge into `develop`; `main` only takes what `develop` already has, as a fast-forward with a clean tree and a passing security audit. Hotfixes branch from `main` and go straight back into `develop`. Git hooks in `.githooks/` enforce this (`git config core.hooksPath .githooks`).

## Status

Pre-pilot. The Mac app, Chrome extension, bridge, Guided Goals and Butler bar are built and tested; the intelligence runtime and Supervisor are in progress behind their consents. Feedback and careful critique are welcome.
