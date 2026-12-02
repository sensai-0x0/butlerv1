"""A human decision on a candidate. Agents may propose but never approve."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum

from ._common import new_id, utc_now


class Verdict(StrEnum):
    APPROVE = "approve"
    REJECT = "reject"


@dataclass(frozen=True, slots=True)
class ApprovalDecision:
    candidate_id: str
    verdict: Verdict
    reviewer: str
    rationale: str
    decided_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("appr"))
