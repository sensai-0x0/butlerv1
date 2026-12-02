---
title: "Runtime security and privacy"
status: proposed
updated: 2026-12-02
---

# Runtime security and privacy

## Trust boundaries

| Boundary | Control |
|---|---|
| Swift ↔ runtime | stdio pipes only. Frames are schema-validated on both sides, and the 1 MiB cap is enforced before allocation. No network listener. |
| Runtime ↔ provider | HTTPS through the provider SDK, only while cloud-inference consent is on. |
| Model output ↔ Butler | Untrusted. Structured output is schema-validated, and tool calls are proposals that go through the `ToolRegistry` gate. |

## Credentials

- Keys live in the Keychain (`kSecAttrSynchronizable = false`), owned by `KeychainService`. `CredentialBroker` (P3) answers `host.credentials.get` only for the active provider, only while consent is on, and audit-logs each access by shape.
- The runtime holds a key for the duration of one provider call and never caches it, writes it to disk, or logs it.
- The supervisor launches the runtime with a **scrubbed environment**: an allow-list of `PATH`, `HOME`, `TMPDIR`, `LANG`, `PYTHONUNBUFFERED`, and `PYTHONDONTWRITEBYTECODE`. No `*_API_KEY` is inherited.

## Consent

- Cloud inference has its own off-by-default toggle (P3.2), separate from learning consent.
- Revoking it bumps the consent generation, cancels in-flight requests, and makes `host.credentials.get` fail with `policy_denied`.

## Logging

The runtime and supervisor log shape only: request id, method, model profile, provider and model, token counts, latency, and error class. They never log prompts, completions, context snippets, tool arguments, or keys. The Python logger writes to stderr, and a test asserts that a secret given to the runtime never appears in stderr.

## Developer tracing (ADR-0005)

LangSmith tracing is the runtime's only egress besides the provider call. It is off by default, needs an explicit project and an owner-only key file, and sends shape and usage only unless `--langsmith-include-content` is passed. The runtime pins `LANGSMITH_REVISION_ID` so the SDK never runs `git`. Release builds never enable tracing.

## Residual risks (to be addressed in P3.6 and P7.5)

- The runtime is an unsandboxed child process of a non-sandboxed app. It inherits the user's file access. Mitigations are planned: a restricted working directory, closed inherited fds, and resource limits.
- Provider retention and data-use terms need review before the pilot (P7.5), and the result must be shown in the consent copy.
- Dev builds run the runtime from a uv environment (D2). Packaging and signing inside `Butler.app` are still open.
