"""supervisor.maintain: Butler.app runs a prune; in the phase epoch the mem_agent calls models through the host."""

from __future__ import annotations

import base64
import io
import json
import os
import struct
from pathlib import Path
from typing import Any

import factories as f
from butler_supervisor.api.framing import read_frame
from butler_supervisor.api.protocol import METHOD_MODELS
from butler_supervisor.api.server import SupervisorServer
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.fast import hypothesis_id
from butler_supervisor.maintenance.mem_agent import JUDGE_PROFILE
from butler_supervisor.storage.database import open_store
from butler_supervisor.storage.records import RecordStore
from conftest import SteppingClock


def frame(payload: dict[str, Any]) -> bytes:
    body = json.dumps(payload).encode()
    return struct.pack("<I", len(body)) + body


def req(rid: str, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    return {"protocol_version": 1, "id": rid, "method": method, "params": params or {}}


def _hello(key: str, mode: str) -> dict[str, Any]:
    return req("h", "supervisor.hello", {"protocol_version": 1, "host_version": "t", "workspace_id": f.WS,
                                         "mode": mode, "policy_sha256": "0" * 64, "store_key_b64": key,
                                         "approval_public_key_b64": base64.b64encode(b"\x02" * 32).decode()})


def _serve(store_dir: Path, inbound: list[dict[str, Any]], clock: SteppingClock) -> dict[str, dict[str, Any]]:
    writer = io.BytesIO()
    assert SupervisorServer(store_dir, clock=clock).serve(io.BytesIO(b"".join(frame(x) for x in inbound)), writer) == 0
    writer.seek(0)
    frames = [json.loads(b) for b in iter(lambda: read_frame(writer), None)]
    return {fr.get("in_reply_to") or fr["id"]: fr for fr in frames}


def _seed(store_dir: Path, key_b64: str, clock: SteppingClock) -> None:
    store = open_store(store_dir, base64.b64decode(key_b64), f.WS)
    try:
        RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": "identified"}))
    finally:
        store.close()


def test_maintain_runs_the_loops_and_the_mem_agent_through_the_host(store_dir: Path) -> None:
    key = base64.b64encode(os.urandom(32)).decode()
    clock = SteppingClock()
    _seed(store_dir, key, clock)
    verdict = {"verdicts": [{"memory_id": hypothesis_id("find-1"), "value": 0.9, "action": "keep", "reason": "ok"}]}
    host_reply = {"protocol_version": 1, "id": "b-1", "in_reply_to": "h-1", "result": {
        "output": verdict, "model": "claude-opus-5-5", "model_tier": "deep", "input_tokens": 10, "output_tokens": 5}}
    by = _serve(store_dir, [_hello(key, "reflect"), req("m", "supervisor.maintain", {"milestone": True}),
                            host_reply, req("s", "supervisor.status"), req("q", "supervisor.shutdown")], clock)
    assert by["h-1"]["method"] == "host.model.generate" and by["h-1"]["params"]["profile"] == JUDGE_PROFILE
    result = by["m"]["result"]
    loops = {x["loop"]: x for x in result["loops"]}
    assert set(loops) == {"fast", "session", "phase"} and result["purged_events"] == 0
    assert loops["fast"]["counts"]["created"] == 1
    assert loops["phase"]["status"] == "completed" and loops["phase"]["counts"]["kept"] == 1
    assert by["s"]["result"]["supervise_calls_today"] == 1  # the judge call counted in the shared budget


def test_maintain_is_refused_in_observe_mode(store_dir: Path) -> None:
    key = base64.b64encode(os.urandom(32)).decode()
    by = _serve(store_dir, [_hello(key, "observe"), req("m", "supervisor.maintain"), req("q", "supervisor.shutdown")],
                SteppingClock())
    assert by["m"]["error"]["code"] == "not_allowed"


def test_maintain_is_in_the_protocol() -> None:
    params, result = METHOD_MODELS["supervisor.maintain"]
    assert params is not None and params.model_validate({}).milestone is False
    assert set(result.model_fields) == {"purged_events", "purged_dead_letters", "loops"}
