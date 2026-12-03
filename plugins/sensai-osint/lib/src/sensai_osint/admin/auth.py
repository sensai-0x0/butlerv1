"""Admin authentication.

- Allow-list: SHA-256 digests of normalised addresses, in code (adding an admin is a code change). The address
  itself is not stored in the repository.
- First login for an allow-listed address asks for a new password (12+ characters, confirmed); it is stored in
  ADMIN_USERS as a salted scrypt hash, never in plain text.
- Five failed attempts lock the account for 15 minutes.
- A successful login issues a random session token: its hash goes to ADMIN_USERS with an expiry, the token itself
  to the Keychain, so later commands (and quiet background runs) authenticate without prompting.
"""

from __future__ import annotations

import hashlib
import hmac
import os
import secrets
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime, timedelta

import psycopg

from sensai_osint.models import now

ADMIN_ALLOWLIST: frozenset[str] = frozenset({
    "111e2839d00faacc65eb3a88c05e29372ac9c881a09b12e74edaa8be898ed9ff",
})
MIN_PASSWORD_LENGTH = 12
MAX_FAILURES = 5
LOCKOUT = timedelta(minutes=15)
SESSION_LIFETIME = timedelta(hours=12)
SCRYPT = {"n": 2**15, "r": 8, "p": 1, "maxmem": 64 * 1024 * 1024, "dklen": 32}


class AdminError(Exception):
    pass


def normalise_email(email: str) -> str:
    return email.strip().lower()


def email_digest(email: str) -> str:
    return hashlib.sha256(normalise_email(email).encode()).hexdigest()


def hash_password(password: str, salt: bytes | None = None) -> str:
    salt = salt or os.urandom(16)
    derived = hashlib.scrypt(password.encode(), salt=salt, **SCRYPT)
    return f"scrypt${SCRYPT['n']}${SCRYPT['r']}${SCRYPT['p']}${salt.hex()}${derived.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        scheme, n, r, p, salt, expected = stored.split("$")
    except ValueError:
        return False
    if scheme != "scrypt":
        return False
    derived = hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt), n=int(n), r=int(r), p=int(p),
                             maxmem=SCRYPT["maxmem"], dklen=len(expected) // 2)
    return hmac.compare_digest(derived.hex(), expected)


def _token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


@dataclass(frozen=True)
class Session:
    admin_id: str
    token: str
    expires_at: datetime


class AdminAuth:
    def __init__(self, db: psycopg.Connection, allowlist: frozenset[str] = ADMIN_ALLOWLIST,
                 clock: Callable[[], datetime] = now) -> None:
        self.db = db
        self.allowlist = allowlist
        self.clock = clock

    def needs_enrolment(self, email: str) -> bool:
        self._allowed(email)
        return self._row(email) is None

    def _allowed(self, email: str) -> str:
        digest = email_digest(email)
        if digest not in self.allowlist:
            raise AdminError("this address is not an admin")
        return digest

    def _row(self, email: str) -> tuple | None:
        return self.db.execute("SELECT admin_id, password_hash, failed_attempts, locked_until FROM admin_users"
                               " WHERE email_digest = %s", (email_digest(email),)).fetchone()

    def enrol(self, email: str, password: str, confirmation: str) -> Session:
        digest = self._allowed(email)
        if self._row(email) is not None:
            raise AdminError("already enrolled; log in instead")
        if password != confirmation:
            raise AdminError("the passwords do not match")
        if len(password) < MIN_PASSWORD_LENGTH or password.lower() == password or password.isalpha():
            raise AdminError(f"use at least {MIN_PASSWORD_LENGTH} characters with mixed case and a digit or symbol")
        admin_id = f"admin-{secrets.token_hex(6)}"
        with self.db.transaction():
            self.db.execute("INSERT INTO admin_users (admin_id, email_digest, password_hash, created_at,"
                            " failed_attempts) VALUES (%s, %s, %s, %s, 0)",
                            (admin_id, digest, hash_password(password), self.clock()))
        return self._issue(admin_id)

    def login(self, email: str, password: str) -> Session:
        self._allowed(email)
        row = self._row(email)
        if row is None:
            raise AdminError("not enrolled yet; set a password first")
        admin_id, stored, failures, locked_until = row
        if locked_until and locked_until > self.clock():
            raise AdminError("too many failed attempts; try again later")
        if not verify_password(password, stored):
            failures += 1
            locked = self.clock() + LOCKOUT if failures >= MAX_FAILURES else None
            with self.db.transaction():
                self.db.execute("UPDATE admin_users SET failed_attempts = %s, locked_until = %s WHERE admin_id = %s",
                                (0 if locked else failures, locked, admin_id))
            raise AdminError("wrong password")
        return self._issue(admin_id)

    def _issue(self, admin_id: str) -> Session:
        token = secrets.token_urlsafe(32)
        expires = self.clock() + SESSION_LIFETIME
        with self.db.transaction():
            self.db.execute("UPDATE admin_users SET failed_attempts = 0, locked_until = NULL, session_hash = %s,"
                            " session_expires = %s, last_login = %s WHERE admin_id = %s",
                            (_token_hash(token), expires, self.clock(), admin_id))
        return Session(admin_id, token, expires)

    def check(self, token: str | None) -> str:
        """Returns the admin id for a valid, unexpired session token."""
        if not token:
            raise AdminError("not logged in (sensai-osint admin login)")
        row = self.db.execute("SELECT admin_id, session_expires FROM admin_users WHERE session_hash = %s",
                              (_token_hash(token),)).fetchone()
        if row is None or row[1] is None or row[1] <= self.clock():
            raise AdminError("session expired; log in again (sensai-osint admin login)")
        return row[0]

    def enable_background(self, admin_id: str) -> str:
        """A revocable token for quiet background runs (stored hashed; the token itself goes to the Keychain)."""
        token = secrets.token_urlsafe(32)
        with self.db.transaction():
            self.db.execute("UPDATE admin_users SET background_hash = %s WHERE admin_id = %s",
                            (_token_hash(token), admin_id))
        return token

    def disable_background(self, admin_id: str) -> None:
        with self.db.transaction():
            self.db.execute("UPDATE admin_users SET background_hash = NULL WHERE admin_id = %s", (admin_id,))

    def check_background(self, token: str | None) -> str:
        if not token:
            raise AdminError("background runs are not enabled (sensai-osint admin background enable)")
        row = self.db.execute("SELECT admin_id FROM admin_users WHERE background_hash = %s",
                              (_token_hash(token),)).fetchone()
        if row is None:
            raise AdminError("background runs were disabled or the token is stale")
        return row[0]

    def logout(self, token: str | None) -> None:
        if token:
            with self.db.transaction():
                self.db.execute("UPDATE admin_users SET session_hash = NULL, session_expires = NULL"
                                " WHERE session_hash = %s", (_token_hash(token),))
