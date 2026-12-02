"""Use case: the fast loop. Record, acknowledge and reverse decisions in the session journal.

Stdlib-only and offline: works through any `CaptureContext`, so the CLI's `decide` command and
the hooks never need the database. The session loop later flushes these records to Postgres.
"""

from __future__ import annotations

import os
import re
import tempfile
from collections.abc import Sequence
from dataclasses import replace

from ..config import Config
from ..domain.decision import (
    MAX_ALTERNATIVE_CHARS,
    MAX_ALTERNATIVES,
    MAX_DECISION_CHARS,
    MAX_REASON_CHARS,
    Decision,
    DecisionStatus,
    fold_decisions,
    status_update,
)
from ..ingestion.redaction import contains_secret, redact
from ..storage.ports import ExperienceSink
from . import CaptureContext

CLI_SESSION = "cli"
SAFE_SESSION_RE = re.compile(r"^[A-Za-z0-9_-]{1,100}$")
MIN_REVERSAL_REASON_CHARS = 5
FILE_MODE = 0o600
DIR_MODE = 0o700


class DecisionError(ValueError):
    """A decision could not be recorded as asked."""


def _clean(text: str, limit: int, label: str) -> str:
    collapsed = " ".join(text.split())
    if len(collapsed) > limit:
        raise DecisionError(f"{label} exceeds {limit} chars")
    if contains_secret(collapsed):
        raise DecisionError(f"{label} appears to contain a secret; decisions must never hold credentials")
    return redact(collapsed, max_chars=limit)


def session_decisions(sink: ExperienceSink, session_id: str) -> list[Decision]:
    return fold_decisions(sink.for_session(session_id))


def decide(
    ctx: CaptureContext,
    session_id: str,
    text: str,
    reason: str = "",
    alternatives: Sequence[str] = (),
    durable: bool = False,
) -> Decision:
    if not text.strip():
        raise DecisionError("decision text is required")
    if len(alternatives) > MAX_ALTERNATIVES:
        raise DecisionError(f"at most {MAX_ALTERNATIVES} alternatives")
    try:
        decision = Decision(
            session_id=session_id,
            text=_clean(text, MAX_DECISION_CHARS, "decision text"),
            reason=_clean(reason, MAX_REASON_CHARS, "reason"),
            alternatives=tuple(
                _clean(a.replace("|", "/"), MAX_ALTERNATIVE_CHARS, "alternative") for a in alternatives if a.strip()
            ),
            durable=durable,
            decided_at=ctx.clock(),
        )
    except DecisionError:
        raise
    except ValueError as exc:
        raise DecisionError(str(exc)) from exc
    ctx.experiences.add(decision.to_experience())
    return decision


def _find(ctx: CaptureContext, session_id: str, decision_id: str) -> Decision:
    for decision in session_decisions(ctx.experiences, session_id):
        if decision.id == decision_id:
            if decision.status is DecisionStatus.REVERSED:
                raise DecisionError(f"decision {decision_id} is already reversed")
            return decision
    raise DecisionError(f"unknown decision {decision_id} in session {session_id}")


def acknowledge(ctx: CaptureContext, session_id: str, decision_id: str) -> Decision:
    decision = _find(ctx, session_id, decision_id)
    ctx.experiences.add(status_update(decision, DecisionStatus.ACKNOWLEDGED, "", ctx.clock()))
    return replace(decision, status=DecisionStatus.ACKNOWLEDGED)


def reverse(ctx: CaptureContext, session_id: str, decision_id: str, reason: str) -> Decision:
    if len(reason.strip()) < MIN_REVERSAL_REASON_CHARS:
        raise DecisionError(f"a reason of at least {MIN_REVERSAL_REASON_CHARS} chars is required to reverse")
    cleaned = _clean(reason, MAX_REASON_CHARS, "reason")
    decision = _find(ctx, session_id, decision_id)
    ctx.experiences.add(status_update(decision, DecisionStatus.REVERSED, cleaned, ctx.clock()))
    return replace(decision, status=DecisionStatus.REVERSED, reversal_reason=cleaned)


def current_session(config: Config) -> str:
    """The live Claude Code session (written by the SessionStart hook), else `cli`."""
    try:
        raw = config.current_session_path.read_text(encoding="utf-8").strip()
    except OSError:
        return CLI_SESSION
    return raw if SAFE_SESSION_RE.match(raw) else CLI_SESSION


def set_current_session(config: Config, session_id: str) -> bool:
    """Atomically record the live session. Unsafe ids are refused (returns False), never written."""
    if not SAFE_SESSION_RE.match(session_id):
        return False
    home = config.current_session_path.parent
    home.mkdir(parents=True, exist_ok=True)
    os.chmod(home, DIR_MODE)
    fd, tmp = tempfile.mkstemp(prefix=".session-", dir=home)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(session_id)
        os.chmod(tmp, FILE_MODE)
        os.replace(tmp, config.current_session_path)
    except BaseException:
        os.unlink(tmp)
        raise
    return True
