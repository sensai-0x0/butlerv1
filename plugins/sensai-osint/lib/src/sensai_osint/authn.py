"""Touch ID approvals (compiled `sensai-authn` helper) and Keychain keys and secrets (in-process via `keyring`).

Keys and secrets never appear in argv, environment variables, files or logs: they move between the Keychain and
this process's memory only. The helper handles no secrets at all.
"""

from __future__ import annotations

import base64
import getpass
import os
import subprocess
from pathlib import Path
from typing import Protocol

import keyring

from sensai_osint.store.cluster import DEFAULT_HOME

PLUGIN_ROOT = Path(__file__).resolve().parents[3]
SOURCE = PLUGIN_ROOT / "authn" / "sensai-authn.swift"
SERVICE = "com.metacogna.sensai-osint"
SEAL_ACCOUNT, LOOKUP_ACCOUNT = "store.seal", "store.lookup"


class AuthnError(Exception):
    pass


class Approver(Protocol):
    def confirm(self, reason: str) -> str | None:
        """Ask the person to confirm; returns an authentication reference, or None when refused."""


class Secrets(Protocol):
    def store_keys(self) -> tuple[bytes, bytes]: ...

    def secret(self, account: str) -> str | None: ...


class TouchIdApprover:
    def __init__(self, home: Path = DEFAULT_HOME) -> None:
        self.binary = home / "bin" / "sensai-authn"

    def ensure_built(self) -> Path:
        if self.binary.exists() and self.binary.stat().st_mtime >= SOURCE.stat().st_mtime:
            return self.binary
        self.binary.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        proc = subprocess.run(["/usr/bin/swiftc", "-O", "-o", str(self.binary), str(SOURCE)], capture_output=True,
                              text=True, check=False)
        if proc.returncode != 0:
            raise AuthnError(f"could not build sensai-authn: {proc.stderr.strip()[:400]}")
        os.chmod(self.binary, 0o700)
        return self.binary

    def confirm(self, reason: str) -> str | None:
        proc = subprocess.run([str(self.ensure_built()), reason], capture_output=True, text=True, check=False)
        return f"local_authentication:{proc.stdout.strip()}" if proc.returncode == 0 else None


class KeychainSecrets:
    """Store keys are created on first use (32 random bytes) and kept only in the Keychain."""

    def _key(self, account: str) -> bytes:
        stored = keyring.get_password(SERVICE, account)
        if stored is None:
            stored = base64.b64encode(os.urandom(32)).decode()
            keyring.set_password(SERVICE, account, stored)
        return base64.b64decode(stored)

    def store_keys(self) -> tuple[bytes, bytes]:
        return self._key(SEAL_ACCOUNT), self._key(LOOKUP_ACCOUNT)

    def secret(self, account: str) -> str | None:
        return keyring.get_password(SERVICE, account)

    def set_secret(self, account: str) -> bool:
        value = getpass.getpass(f"Secret for {account} (not echoed): ").strip()
        if not value:
            return False
        keyring.set_password(SERVICE, account, value)
        return True
