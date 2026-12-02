"""AES-256-GCM sealing for content-bearing record bodies and backups (ADR-0007).

Butler.app creates the key, keeps it in the Keychain and passes it in `supervisor.hello`; the Supervisor never
persists it. Each blob binds its purpose (table and id) as associated data, so a blob moved to another row or
table fails to open.
"""

from __future__ import annotations

import base64
import os

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"BSV1"
NONCE_BYTES = 12
KEY_BYTES = 32


class SealError(Exception):
    """A blob could not be opened: wrong key, wrong purpose, truncated or tampered."""


class Sealer:
    def __init__(self, key: bytes) -> None:
        if len(key) != KEY_BYTES:
            raise ValueError("store key must be 32 bytes")
        self._aead = AESGCM(key)

    @classmethod
    def from_b64(cls, value: str) -> Sealer:
        return cls(base64.b64decode(value, validate=True))

    def seal(self, plaintext: bytes, purpose: str) -> bytes:
        nonce = os.urandom(NONCE_BYTES)
        return MAGIC + nonce + self._aead.encrypt(nonce, plaintext, purpose.encode("utf-8"))

    def open(self, blob: bytes, purpose: str) -> bytes:
        if len(blob) < len(MAGIC) + NONCE_BYTES + 16 or not blob.startswith(MAGIC):
            raise SealError("not a sealed blob")
        nonce = blob[len(MAGIC):len(MAGIC) + NONCE_BYTES]
        try:
            return self._aead.decrypt(nonce, blob[len(MAGIC) + NONCE_BYTES:], purpose.encode("utf-8"))
        except InvalidTag as error:
            raise SealError("sealed blob failed authentication") from error


KEY_CHECK_PURPOSE = "store_meta:key_check"
KEY_CHECK_PLAINTEXT = b"butler-supervisor-store"
