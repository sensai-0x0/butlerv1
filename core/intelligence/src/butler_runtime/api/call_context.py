"""The model request a host call is made on behalf of.

Set once per model call by the server; read by the host client so `host.memory.search` and `host.tool.propose`
tell Butler for Mac which turn they belong to (shape-only supervision joins them to that turn). asyncio copies
context into child tasks, so the value follows the call without being threaded through every function.
"""

from __future__ import annotations

from contextvars import ContextVar

current_request_id: ContextVar[str | None] = ContextVar("butler_current_request_id", default=None)
