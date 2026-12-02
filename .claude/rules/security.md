# Security

- **No secrets in the repo.** API keys, OAuth tokens, and the consent marker belong in the macOS Keychain (`kSecAttrSynchronizable = false`) or local env. `pre_tool_guard.py` denies writes of `.env` files or credential-shaped content.
- **No surveillance APIs.** Don't use screen capture, microphone capture, global event taps, clipboard polling, or keystroke logging. The macOS and Chrome guards enforce this on every write.
- **No network listeners for IPC.** Don't run TCP, HTTP, or WebSocket servers for the bridge. Chrome code never calls `localhost`.
- **Validate at every boundary.** Bridge frames, LLM output, tool args, connector responses, and eval datasets are untrusted until they pass schema validation. On failure, fail closed.
- **Minimal MV3 permissions.** Use the allow-list from `.agents/rules/chrome.md`. `tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>`, `eval`, and `new Function` are forbidden.
- **Logs carry shape, not content.** Never log credentials, note text, page text, file paths in product telemetry, URLs with queries, or bridge payloads.
- **Destructive commands need a human.** Force-pushing to main is denied. Pushing to main, `git reset --hard`, `git clean -f`, and signing or notarization each need confirmation.
- Before a commit that touches auth, the bridge, permissions, connectors, or storage, run the `butler-security-audit` skill. If you find a security issue, stop and fix CRITICAL findings before continuing.
