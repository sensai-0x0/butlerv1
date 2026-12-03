# ADR-0017: Swift ToolRegistry stays the single tool authority; the runtime only proposes

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

The proposal suggested a new capability registry in YAML inside the runtime. Butler already has ToolRegistry (risk levels read/low_risk_write/high_risk_write, 6-step pre-call gate), SafeValidator, and ActionRunner. Two registries would drift and let the model path bypass the gate.

## Decision

No tool registry in Python. The runtime receives the session's allowed tool definitions from the host (derived from ToolRegistry plus consent), passes them to the model, and forwards any model tool call via host.tool.propose. Swift runs ToolRegistry gate -> SafeValidator -> approval UI if required -> ActionRunner and returns the result. Proposal approval levels map onto existing riskLevel/approvalPolicy. memory.promote is human-only and never model-proposable; email.send and browser.navigate are not added.

## Consequences

New model-usable tools are added to the Swift registry with metadata. The model cannot grant itself a capability. Tool results flow back through the RPC channel and are subject to generation checks.

## Alternatives considered

Python capability registry mirroring Swift (rejected: two authorities); let the runtime execute read-only tools directly (rejected: runtime must never open the encrypted store).
