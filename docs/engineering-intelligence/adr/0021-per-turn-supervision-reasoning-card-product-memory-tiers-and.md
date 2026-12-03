# ADR-0021: Per-turn supervision, reasoning card, product memory tiers and person-approved lessons

- **Status:** Proposed
- **Date:** 2026-12-02
- **Revised:** 2026-12-03, to match the code as built (still Proposed)
- **Deciders:** _pending human review_

## Context

Answers should be structured and say what they are based on, and Butler should notice durable lessons without storing anything the person has not approved. Product memory is a flat lexical search today.

## Decision

RequestMetadata.supervision = none | reflect (default) | card. reflect builds a deterministic, shape-only TurnReflection with no extra model call. card (Ask tab) adds one fast-tier reflect.card call after the answer streams and before done, returning a schema-validated ReasoningCard (basedOn by source index, assumptions, confidence, open questions, next step); source tiers are mapped from host-labelled items, never from the model; a failed card never loses the answer. Product memory gains four tiers over existing stores: working (transcript), episodic (saved conversations, goals, history), semantic (notes, projects, approved lessons), procedural (routines, workflows), labelled by the host; retrieval uses a deterministic retrieval plan with a per-tier quota. Amends ADR-0017: memory.note.propose becomes model-proposable, offered only when learning is enabled; proposals wait in memory until the person approves; approved lessons are stored sealed (migration `v10_lessons`, `EncryptedStore+Lessons.swift`) and retrieved as information, never instructions. memory.promote stays human-only. The wire name is memoryTier everywhere, since tier already means the model tier.

## Consequences

One fast-tier call per Ask turn (about 1-2 s before the turn completes; text already visible). Schema additions to ModelRequest, ModelResponse and memory search. An invalid card is stripped by Swift rather than treated as a protocol violation (the card is advisory). EncryptedStore migrations live in their own file (`EncryptedStore+Schema.swift`, file size limit).

## Alternatives considered

Structured worker output carrying the card (rejected: breaks streaming and the tool loop); card after done (rejected: done is terminal); LLM-chosen retrieval plan (rejected: cost, non-determinism); auto-stored lessons (rejected: the person approves memory).
