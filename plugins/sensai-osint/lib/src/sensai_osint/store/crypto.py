"""Row sealing (AES-256-GCM bound to table and row) and keyed lookup (HMAC-SHA256), with keys from the Keychain."""

from __future__ import annotations

import hashlib
import hmac
import json
import os
from typing import Any

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"SOS1"


class SealError(Exception):
    pass


class Sealer:
    def __init__(self, seal_key: bytes, lookup_key: bytes) -> None:
        if len(seal_key) != 32 or len(lookup_key) != 32:
            raise ValueError("keys must be 32 bytes")
        self._aead = AESGCM(seal_key)
        self._lookup = lookup_key

    def seal(self, value: Any, purpose: str) -> bytes:
        nonce = os.urandom(12)
        plaintext = json.dumps(value, sort_keys=True, separators=(",", ":"), default=str).encode()
        return MAGIC + nonce + self._aead.encrypt(nonce, plaintext, purpose.encode())

    def open(self, blob: bytes | memoryview, purpose: str) -> Any:
        data = bytes(blob)
        if not data.startswith(MAGIC) or len(data) < 32:
            raise SealError("not a sealed value")
        try:
            return json.loads(self._aead.decrypt(data[4:16], data[16:], purpose.encode()))
        except InvalidTag as error:
            raise SealError("sealed value failed authentication (wrong key, row or tampering)") from error

    def lookup(self, text: str) -> str:
        """Deterministic keyed digest for equality lookups on sealed values."""
        return hmac.new(self._lookup, text.encode(), hashlib.sha256).hexdigest()
