"""Redaction applied to every string before it is persisted or injected into context.

Mirrors Butler's product rule: never log raw credentials, keystrokes, page contents, or
personal identifiers. Redaction is lossy by design; we keep shape, never secrets.
"""

from __future__ import annotations

import re
from pathlib import Path

REDACTED = "[REDACTED]"

SECRET_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("private_key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)")),
    ("anthropic_key", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{16,}")),
    ("openai_key", re.compile(r"\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}")),
    ("github_token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|\bgithub_pat_[A-Za-z0-9_]{40,}")),
    ("google_key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("aws_access_key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("slack_token", re.compile(r"\bxox[abposr]-[A-Za-z0-9-]{10,}")),
    ("notion_token", re.compile(r"\b(?:ntn|secret)_[0-9A-Za-z]{30,}\b")),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}")),
    ("bearer", re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]{16,}")),
    # A password in a URL's userinfo. A ${VAR} or {{var}} password is a template, and a loopback
    # host (localhost, 127.0.0.1, ::1) is a throwaway local/CI login that can't be used remotely.
    (
        "url_credentials",
        re.compile(
            r"(?i)\b[a-z][a-z0-9+.-]*://[^\s/:@]+:[^\s/@${}]+@"
            r"(?!(?:localhost|127\.0\.0\.1|\[::1\])(?:[:/'\"\s]|$))"
        ),
    ),
    (
        "assignment",
        re.compile(
            r"(?i)\b(password|passwd|secret|token|api[_-]?key|client[_-]?secret|access[_-]?key)"
            r"(\s*[:=]\s*)(['\"]?)[^\s'\"]{6,}\3"
        ),
    ),
)

# Blocking (contains_secret) is high-precision because a hit denies the write: a credential-named
# assignment counts only when its value is a literal that looks like a credential, never code
# such as `getToken()`, `process.env.X`, `self._token`, `${TOKEN}` or a type annotation.
_SECRET_NAME = r"(?:password|passwd|secret|token|api[_-]?key|client[_-]?secret|access[_-]?key)"
LITERAL_ASSIGNMENT_RE = re.compile(
    rf"(?i)(?:\b|_){_SECRET_NAME}\s*[:=]\s*"
    r"(?:(['\"])(?P<quoted>[^'\"\s]{8,})\1|(?P<bare>[A-Za-z0-9_+/=-]{16,})(?=$|[\s,;]))",
    re.MULTILINE,
)
PLACEHOLDER_RE = re.compile(r"(?i)example|placeholder|changeme|change_me|dummy|fake|redacted|your[_-]|xxx|<|\{")
ENV_NAME_RE = re.compile(r"^[A-Z][A-Z0-9_]*$")
_BLOCKING = tuple(pattern for name, pattern in SECRET_PATTERNS if name != "assignment")

EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
HOME_RE = re.compile(r"/(?:Users|home)/[^/\s]+")
URL_QUERY_RE = re.compile(r"(https?://[^\s?#]+)[?#][^\s]*")


def _looks_like_credential(value: str) -> bool:
    has_letter = any(ch.isalpha() for ch in value)
    has_digit = any(ch.isdigit() for ch in value)
    return has_letter and has_digit and not PLACEHOLDER_RE.search(value) and not ENV_NAME_RE.match(value)


def contains_secret(text: str) -> bool:
    """True if `text` holds a credential; a hit makes pre_tool_guard deny the write.

    Known token formats always count. A credential-named assignment counts only when its value
    is a quoted literal (8+ chars) or a bare token (16+ chars) mixing letters and digits, and is
    not a placeholder or an env-var name. `redact()` stays broad: it also strips code-valued
    assignments from captured text, which is lossy by design.
    """
    if any(pattern.search(text) for pattern in _BLOCKING):
        return True
    return any(
        _looks_like_credential(match.group("quoted") or match.group("bare"))
        for match in LITERAL_ASSIGNMENT_RE.finditer(text)
    )


def _redact_secrets(text: str) -> str:
    for name, pattern in SECRET_PATTERNS:
        if name == "assignment":
            text = pattern.sub(lambda m: f"{m.group(1)}{m.group(2)}{REDACTED}", text)
        else:
            text = pattern.sub(REDACTED, text)
    return text


def redact(text: str, max_chars: int | None = None) -> str:
    """Strip secrets, emails, home directories, and URL query strings; optionally truncate."""
    if not text:
        return ""
    cleaned = _redact_secrets(text)
    cleaned = EMAIL_RE.sub("[EMAIL]", cleaned)
    cleaned = HOME_RE.sub("~", cleaned)
    cleaned = URL_QUERY_RE.sub(r"\1?[QUERY]", cleaned)
    cleaned = " ".join(cleaned.split())
    if max_chars is not None and len(cleaned) > max_chars:
        cleaned = cleaned[: max(0, max_chars - 1)].rstrip() + "…"
    return cleaned


def relativize(path: str, root: Path) -> str:
    """Return a repo-relative POSIX path, or a redacted basename for paths outside the repo."""
    if not path:
        return ""
    candidate = Path(path)
    if not candidate.is_absolute():
        return candidate.as_posix()
    try:
        return candidate.resolve().relative_to(root.resolve()).as_posix()
    except (ValueError, OSError):
        return f"<outside-repo>/{candidate.name}"
