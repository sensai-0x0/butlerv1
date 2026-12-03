---
paths:
  - "core/chrome/**"
---

# Chrome MV3 extension

Before changing anything here, read `.agents/rules/chrome.md` and `core/chrome/AGENTS.md`. Never miss:
- Permissions are only `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`. Never `tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>`, `eval` or `new Function`.
- Content scripts never inject wrapper nodes into host or `contenteditable` content, and nothing runs on the keystroke path.
- Talk to the Mac only through `butler-bridge` (Native Messaging); never call `localhost`.
- Run `python3 .agents/hooks/chrome-guard.py --scan core/chrome` and `bun run lint && bun run typecheck && bun run test`.
