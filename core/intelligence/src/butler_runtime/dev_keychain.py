"""Developer-only Keychain access for the CLI harness (never used by the supervised runtime).

Keys live in the login Keychain under the same service/account names Butler for Mac uses, so
nothing is ever stored in plaintext. Store one (you are prompted for the value; it is not echoed):

    security add-generic-password -U -s com.metacogna.butler -a butler.provider.anthropic.key -w
"""

from __future__ import annotations

import asyncio
import subprocess

SERVICE = "com.metacogna.butler"
ACCOUNTS = {
    "anthropic": "butler.provider.anthropic.key",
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
            f"  security add-generic-password -U -s {SERVICE} -a {account} -w"
        )
    return value


async def keychain_credentials(name: str) -> str:
    """CredentialSupplier backed by the login Keychain (dev harness only)."""
    return await asyncio.to_thread(keychain_secret, name)
