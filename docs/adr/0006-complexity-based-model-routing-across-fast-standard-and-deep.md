# ADR-0006: Complexity-based model routing across fast, standard and deep tiers

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

Butler's tasks range from one-line summaries to multi-step planning. Sending everything to the largest model wastes cost and latency; sending everything to a small model hurts quality on hard tasks. The product owner asked for summarisation on Haiku or Gemini Flash and complex work on larger models.

## Decision

Call sites name task profiles, never models. The runtime maps each request to a tier: fast (claude-haiku-5-5 at low effort, or gemini-2.5-flash when chosen), standard (claude-opus-5-5 at medium effort; gemini-2.5-pro fallback), deep (claude-opus-5-5 at high effort; gemini-2.5-pro fallback). A deterministic classifier (no extra model call) picks the tier from the profile family (summarize/classify fast; extract/draft/critique standard; reason deep) or, for auto profiles, from input size, conversation depth, tool rounds and intent words; callers may override with metadata.complexityHint (the Ask tab's 'Use a larger model'). Each tier is an ordered candidate list filtered by the providers Butler holds keys for; a missing tier steps to the nearest served one. The fast-tier provider (Haiku or Gemini Flash) is a user setting. Tier and reasons are recorded on every trace.

## Consequences

Adds a Gemini adapter alongside Anthropic (ADR-0002's 'prove one first' is relaxed by explicit request). Routing quality must be evaluated (P7.2) and thresholds tuned. Model ids live in one table and a profiles file can override them.

## Alternatives considered

LLM-based router (rejected: extra latency/cost on every call, non-deterministic); single model for everything (rejected by product owner); per-call-site model ids (rejected: scatters policy).
