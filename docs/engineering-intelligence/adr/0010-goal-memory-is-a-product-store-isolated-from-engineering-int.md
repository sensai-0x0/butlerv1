# ADR-0010: Goal memory is a product store isolated from engineering intelligence

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

Guided Goals introduces goal instances, documents, episodes and learnings that are user content. engineering-intelligence/ is dev-time memory for coding agents (.claude/rules/architecture.md). ADR-0006 makes the Mac the owner of memory and consent.

## Decision

Goal data is stored only in the Mac's EncryptedStore behind a GoalRepository port, follows the existing consent generation, is deleted with its goal or when goal history is turned off, and is never logged, synced or sent over butler-bridge. No code or storage path is shared with engineering-intelligence/. Blueprint learnings are proposals for a new blueprint version and never change the registry at runtime.

## Consequences

A test guards the isolation boundary. Deleting a goal removes its documents, episode and derived learnings.

## Alternatives considered

Reusing the engineering-intelligence store (mixes user content with dev-time memory). Letting learnings patch blueprints automatically (silent behaviour change).
