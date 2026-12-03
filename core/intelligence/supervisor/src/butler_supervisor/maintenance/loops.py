"""The memory loops installed by default for maintain()."""

from __future__ import annotations

from butler_supervisor.domain.loops import MemoryLoop
from butler_supervisor.maintenance.fast import run_fast
from butler_supervisor.maintenance.phase import run_phase
from butler_supervisor.maintenance.session import run_session

LOOP_FUNCTIONS = {MemoryLoop.FAST: run_fast, MemoryLoop.SESSION: run_session, MemoryLoop.PHASE: run_phase}
