"""Developer-only Keychain access for the CLI harness (never used by the supervised runtime).

Developer keys live in the login Keychain under their own service, `com.metacogna.butler.dev`, so
they never share an item with Butler for Mac's production keys. Nothing is stored in plaintext.
Store one with an empty trusted-app list (`-T ""`), so every read prompts you instead of being
silently readable by any process that can run /usr/bin/security; prefer a key with spend limits:

    security add-generic-password -U -T "" -s com.metacogna.butler.dev -a butler.provider.anthropic.key -w
"""

from __future__ import annotations

import asyncio
import subprocess

SERVICE = "com.metacogna.butler.dev"
ACCOUNTS = {
    "anthropic": "butler.provider.anthropic.key",
    "gemini": "butler.provider.gemini.key",
    "langsmith": "butler.dev.langsmith.key",
}
SECURITY_TOOL = "/usr/bin/security"


class KeychainLookupError(LookupError):
    pass


def keychain_secret(name: str, *, runner=subprocess.run) -> str:
    """Read one generic password. Raises KeychainLookupError without echoing any value."""
    account = ACCOUNTS.get(name)
    if account is None:
        raise KeychainLookupError(f"no Keychain account is defined for '{name}'")
    result = runner(
        [SECURITY_TOOL, "find-generic-password", "-s", SERVICE, "-a", account, "-w"],
        capture_output=True, text=True, check=False, timeout=30,
    )
    value = (result.stdout or "").strip()
    if result.returncode != 0 or not value:
        raise KeychainLookupError(
            f"no Keychain item for service '{SERVICE}' account '{account}'. Store it with:\n"
            f'  security add-generic-password -U -T "" -s {SERVICE} -a {account} -w'
        )
    return value


async def keychain_credentials(name: str) -> str:
    """CredentialSupplier backed by the login Keychain (dev harness only)."""
    return await asyncio.to_thread(keychain_secret, name)
