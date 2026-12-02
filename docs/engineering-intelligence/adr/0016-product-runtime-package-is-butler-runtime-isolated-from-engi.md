# ADR-0016: Product runtime package is butler_runtime, isolated from engineering intelligence; contracts live in shared/schemas/runtime

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The source proposal named the product package butler_intelligence, which collides with the existing dev-time engineering-intelligence package (CLI butler-intel). Repo rules forbid shared code paths or storage between them. The proposal also put contracts in shared/contracts/, but shared/schemas/ is canonical and shared/schemas/bridge/ sets the subfolder pattern.

## Decision

Name the product package butler_runtime at core/intelligence/src/butler_runtime. A test in each package fails if either imports the other. Runtime contracts are JSON Schemas under shared/schemas/runtime/, with fixtures under shared/schemas/fixtures/runtime/, validated by validate_fixtures.py, and mirrored in Pydantic v2 (and Swift Codable where Swift consumes them).

## Consequences

Two Python packages with similar vocabulary but no shared imports, storage, or credentials. Contract changes follow the existing schema-first flow.

## Alternatives considered

Rename the engineering package (rejected: churn in hooks and docs); a shared base package (rejected: violates the isolation rule).
