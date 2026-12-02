"""RuntimeEnvelope parsing and construction (shared/schemas/runtime/RuntimeEnvelope.schema.json)."""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from typing import Any

from pydantic import ValidationError

from butler_runtime.api.base import WireModel
from butler_runtime.api.errors import ErrorCode, RuntimeErrorModel, RuntimeFault
from butler_runtime.api.events import MODEL_EVENT_ADAPTER, ModelEvent
from butler_runtime.api.methods import PARAMS_BY_METHOD, Method

PROTOCOL_VERSION = 1
SUPPORTED_VERSIONS = frozenset({1})
MAX_DEADLINE_MS = 600_000
_KIND_KEYS = ("method", "result", "error", "event")
_ALLOWED_KEYS = frozenset(
    {"protocolVersion", "id", "method", "params", "result", "error", "event", "inReplyTo", "sessionId", "deadlineMs"}
)


@dataclass(frozen=True)
class Request:
    id: str
    method: Method
    params: WireModel
    session_id: str | None = None
    deadline_ms: int | None = None


@dataclass(frozen=True)
class Response:
    id: str
    in_reply_to: str
    result: dict[str, Any]


@dataclass(frozen=True)
class ErrorFrame:
    id: str
    error: RuntimeErrorModel
    in_reply_to: str | None = None


@dataclass(frozen=True)
class EventFrame:
    id: str
    in_reply_to: str
    event: ModelEvent


Envelope = Request | Response | ErrorFrame | EventFrame


def new_id() -> str:
    return uuid.uuid4().hex


def recover_id(raw: object) -> str | None:
    """Best-effort request id for error replies to frames that failed validation."""
    if isinstance(raw, dict):
        value = raw.get("id")
        if isinstance(value, str) and 0 < len(value) <= 128 and raw.get("method") is not None:
            return value
    return None


def _bounded_str(raw: dict[str, Any], key: str, *, required: bool) -> str | None:
    value = raw.get(key)
    if value is None and not required:
        return None
    if not isinstance(value, str) or not 0 < len(value) <= 128:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, f"Field '{key}' must be a non-empty string.")
    return value


def _parse_request(raw: dict[str, Any], frame_id: str) -> Request:
    if "inReplyTo" in raw:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "A request must not carry inReplyTo.")
    try:
        method = Method(raw["method"])
    except ValueError as exc:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "Unknown method.") from exc
    params_raw = raw.get("params")
    if not isinstance(params_raw, dict):
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "A request needs a params object.")
    deadline = raw.get("deadlineMs")
    if deadline is not None and (
        isinstance(deadline, bool) or not isinstance(deadline, int) or not 1 <= deadline <= MAX_DEADLINE_MS
    ):
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "deadlineMs is out of range.")
    try:
        params = PARAMS_BY_METHOD[method].model_validate(params_raw, by_alias=True, by_name=False)
    except ValidationError as exc:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, f"Invalid params for {method.value}.") from exc
    return Request(
        id=frame_id,
        method=method,
        params=params,
        session_id=_bounded_str(raw, "sessionId", required=False),
        deadline_ms=deadline,
    )


def parse_envelope(raw: object) -> Envelope:
    """Validate a decoded frame. Raises RuntimeFault(invalid_request|unsupported_version)."""
    if not isinstance(raw, dict):
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "A frame must be a JSON object.")
    if set(raw) - _ALLOWED_KEYS:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "The frame has unknown fields.")
    version = raw.get("protocolVersion")
    if version not in SUPPORTED_VERSIONS or isinstance(version, bool):
        raise RuntimeFault(ErrorCode.UNSUPPORTED_VERSION)
    frame_id = _bounded_str(raw, "id", required=True)
    assert frame_id is not None
    kinds = [k for k in _KIND_KEYS if k in raw]
    if len(kinds) != 1:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "A frame needs exactly one of method, result, error, event.")
    kind = kinds[0]
    if kind != "method" and "params" in raw:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "Only requests carry params.")
    if kind == "method":
        return _parse_request(raw, frame_id)
    try:
        if kind == "result":
            in_reply_to = _bounded_str(raw, "inReplyTo", required=True)
            assert in_reply_to is not None
            if not isinstance(raw["result"], dict):
                raise RuntimeFault(ErrorCode.INVALID_REQUEST, "result must be an object.")
            return Response(id=frame_id, in_reply_to=in_reply_to, result=raw["result"])
        if kind == "error":
            error = RuntimeErrorModel.model_validate(raw["error"], by_alias=True, by_name=False)
            return ErrorFrame(id=frame_id, error=error, in_reply_to=_bounded_str(raw, "inReplyTo", required=False))
        in_reply_to = _bounded_str(raw, "inReplyTo", required=True)
        assert in_reply_to is not None
        event = MODEL_EVENT_ADAPTER.validate_python(raw["event"], by_alias=True, by_name=False)
        return EventFrame(id=frame_id, in_reply_to=in_reply_to, event=event)
    except ValidationError as exc:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, f"Invalid {kind} frame.") from exc


def request_frame(method: Method, params: WireModel, *, frame_id: str | None = None) -> dict[str, Any]:
    return {
        "protocolVersion": PROTOCOL_VERSION,
        "id": frame_id or new_id(),
        "method": method.value,
        "params": params.to_wire(),
    }


def result_frame(in_reply_to: str, result: dict[str, Any]) -> dict[str, Any]:
    return {"protocolVersion": PROTOCOL_VERSION, "id": new_id(), "inReplyTo": in_reply_to, "result": result}


def error_frame(fault: RuntimeFault, in_reply_to: str | None) -> dict[str, Any]:
    frame: dict[str, Any] = {"protocolVersion": PROTOCOL_VERSION, "id": new_id(), "error": fault.to_model().to_wire()}
    if in_reply_to is not None:
        frame["inReplyTo"] = in_reply_to
    return frame


def event_frame(in_reply_to: str, event: WireModel) -> dict[str, Any]:
    return {"protocolVersion": PROTOCOL_VERSION, "id": new_id(), "inReplyTo": in_reply_to, "event": event.to_wire()}
