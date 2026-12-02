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
    (
        "assignment",
        re.compile(
            r"(?i)\b(password|passwd|secret|token|api[_-]?key|client[_-]?secret|access[_-]?key)"
            r"(\s*[:=]\s*)(['\"]?)[^\s'\"]{6,}\3"
        ),
    ),
)

EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
HOME_RE = re.compile(r"/(?:Users|home)/[^/\s]+")
URL_QUERY_RE = re.compile(r"(https?://[^\s?#]+)[?#][^\s]*")


def contains_secret(text: str) -> bool:
    return any(pattern.search(text) for _, pattern in SECRET_PATTERNS)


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
