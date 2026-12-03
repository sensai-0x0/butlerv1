"""The stdio server (S4): handshake, policy pin, per-event ingest, status, phase gating, broken frames."""

from __future__ import annotations

import base64
import copy
import hashlib
import io
import json
import os
import struct
import subprocess
import sys
from pathlib import Path

import pytest

import factories as f
from butler_supervisor.api.framing import FrameError, read_frame, write_frame
from butler_supervisor.api.server import SupervisorServer

KEY = base64.b64encode(os.urandom(32)).decode()
PUBLIC = base64.b64encode(b"\x02" * 32).decode()


def frame(payload: dict | bytes) -> bytes:
    body = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
    return struct.pack("<I", len(body)) + body


def request(rid: str, method: str, params: dict | None = None) -> dict:
    return {"protocol_version": 1, "id": rid, "method": method, "params": params or {}}


def hello(policy_sha: str = "0" * 64, workspace: str = "ws-local", key: str = KEY) -> dict:
    return request("h", "supervisor.hello", {"protocol_version": 1, "host_version": "0.9.0", "workspace_id": workspace,
                                             "mode": "observe", "policy_sha256": policy_sha, "store_key_b64": key,
                                             "approval_public_key_b64": PUBLIC})


def run(server: SupervisorServer, *payloads: dict | bytes) -> tuple[int, list[dict]]:
    reader, writer = io.BytesIO(b"".join(frame(p) for p in payloads)), io.BytesIO()
    code = server.serve(reader, writer)
    writer.seek(0)
    replies = []
    while (body := read_frame(writer)) is not None:
        replies.append(json.loads(body))
    return code, replies


@pytest.fixture
def server(store_dir: Path) -> SupervisorServer:
    return SupervisorServer(store_dir)


def test_handshake_ingest_status_shutdown(server: SupervisorServer) -> None:
    good, reflection = f.event("model.call"), f.event("turn.reflection")
    late = f.event("goal.decided", event_id="evt-late", occurred_at="2026-11-01T00:00:00Z")
    tampered = f.event("goal.decided", event_id="evt-bad")
    tampered["payload"]["step_count"] = 99
    free_text = copy.deepcopy(f.event("user.correction", event_id="evt-text"))
    free_text["payload"]["note"] = "the user asked about pricing"
    code, replies = run(server, hello(),
                        request("i1", "supervisor.ingest", {"events": [good, reflection, late, tampered, free_text]}),
                        request("i2", "supervisor.ingest", {"events": [good]}),
                        request("s", "supervisor.status"), request("q", "supervisor.shutdown"),
                        request("after", "supervisor.status"))
    assert code == 0
    by = {r["in_reply_to"]: r for r in replies}
    assert by["h"]["result"]["store_revision"] == "0004"
    assert by["i1"]["result"] == {"accepted": 3, "duplicates": 0, "dead_lettered": 2, "reflect_due": []}
    assert by["i2"]["result"] == {"accepted": 0, "duplicates": 1, "dead_lettered": 0, "reflect_due": []}
    status = by["s"]["result"]
    assert status["events"] == 3 and status["dead_letters"] == 2 and status["mode"] == "observe"
    assert "after" not in by  # nothing is served after shutdown


def test_methods_need_hello_and_later_phases_say_so(server: SupervisorServer) -> None:
    _, replies = run(server, request("s", "supervisor.status"), hello(),
                     request("r", "supervisor.reflect", {"scope": "session", "scope_id": "x"}),
                     request("rb", "supervisor.reflect", {"scope": "workflow"}),
                     request("l", "supervisor.approval.record", {}),
                     request("i", "supervisor.ingest", {"events": []}),
                     request("p", "supervisor.status", {"unexpected": 1}))
    errors = {r["in_reply_to"]: r.get("error", {}).get("code") for r in replies}
    assert errors == {"s": "invalid_request", "h": None, "r": None, "rb": "invalid_request", "l": "invalid_request",
                      "i": "invalid_request", "p": "invalid_request"}
    reflect = next(r for r in replies if r["in_reply_to"] == "r")
    assert reflect["result"] == {"deferred_reason": "mode"}  # observe mode never reflects


def test_policy_pin_and_store_binding(store_dir: Path, tmp_path: Path) -> None:
    policy = tmp_path / "policy.json"
    policy.write_text('{"schemaVersion": 1}')
    pinned = hashlib.sha256(policy.read_bytes()).hexdigest()
    _, replies = run(SupervisorServer(store_dir, policy), hello(policy_sha="1" * 64), hello(policy_sha=pinned))
    assert replies[0]["error"]["code"] == "not_allowed" and "result" in replies[1]
    _, replies = run(SupervisorServer(store_dir), hello(workspace="ws-other"))
    assert replies[0]["error"]["code"] == "store_error"  # the store belongs to another workspace
    other_key = base64.b64encode(os.urandom(32)).decode()
    _, replies = run(SupervisorServer(store_dir), hello(key=other_key))
    assert replies[0]["error"]["code"] == "store_error"


def test_malformed_frames(server: SupervisorServer) -> None:
    code, replies = run(server, b"not json", {"id": "bad", "method": "supervisor.status"}, {"no": "id"},
                        request("ok", "supervisor.hello", {"broken": True}))
    assert code == 0
    assert [(r["in_reply_to"], r["error"]["code"]) for r in replies] == [("bad", "invalid_request"),
                                                                         ("ok", "invalid_request")]
    truncated = io.BytesIO(struct.pack("<I", 50) + b"short")
    assert SupervisorServer(Path("/nonexistent")).serve(truncated, io.BytesIO()) == 2


def test_framing_bounds() -> None:
    with pytest.raises(FrameError):
        read_frame(io.BytesIO(struct.pack("<I", 0)))
    with pytest.raises(FrameError):
        read_frame(io.BytesIO(b"\x01\x00"))
    with pytest.raises(FrameError):
        write_frame(io.BytesIO(), b"")


def test_real_process_speaks_only_frames(store_dir: Path) -> None:
    payload = frame(hello()) + frame(request("i", "supervisor.ingest", {"events": [f.event("model.call")]})) \
        + frame(request("q", "supervisor.shutdown"))
    proc = subprocess.run([sys.executable, "-c", "import sys; from butler_supervisor.cli import serve; "
                           "sys.exit(serve(['--dir', sys.argv[1]]))", str(store_dir)],
                          input=payload, capture_output=True, timeout=60, check=False)
    assert proc.returncode == 0, proc.stderr.decode()[-400:]
    out = io.BytesIO(proc.stdout)
    replies = [json.loads(b) for b in iter(lambda: read_frame(out), None)]
    assert [r["in_reply_to"] for r in replies] == ["h", "i", "q"]
    assert replies[1]["result"]["accepted"] == 1
