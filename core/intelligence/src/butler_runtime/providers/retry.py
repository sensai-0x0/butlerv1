"""Bounded, full-jitter retries for retryable provider faults only."""

from __future__ import annotations

import asyncio
import random
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from typing import TypeVar

from butler_runtime.api.errors import RuntimeFault

T = TypeVar("T")
Sleep = Callable[[float], Awaitable[None]]


@dataclass(frozen=True)
class RetryPolicy:
    attempts: int = 3
    base_delay_s: float = 0.5
    max_delay_s: float = 8.0

    def delay_for(self, attempt: int, fault: RuntimeFault, rng: random.Random) -> float:
        """Full jitter on exponential backoff; a provider retry-after hint wins, capped."""
        if fault.retry_after_ms is not None:
            return min(fault.retry_after_ms / 1000, self.max_delay_s)
        ceiling = min(self.base_delay_s * (2**attempt), self.max_delay_s)
        return rng.uniform(0, ceiling)


async def with_retries[T](
    call: Callable[[], Awaitable[T]],
    policy: RetryPolicy,
    *,
    sleep: Sleep = asyncio.sleep,
    rng: random.Random | None = None,
) -> T:
    rng = rng or random.Random()
    for attempt in range(policy.attempts):
        try:
            return await call()
        except RuntimeFault as fault:
            if not fault.retryable or attempt == policy.attempts - 1:
                raise
            await sleep(policy.delay_for(attempt, fault, rng))
    raise AssertionError("unreachable")  # pragma: no cover
