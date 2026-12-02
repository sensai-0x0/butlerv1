"""The Pydantic mirrors must accept every valid shared fixture and reject every invalid one."""

from __future__ import annotations

import pytest

from butler_runtime.api.envelope import ErrorFrame, EventFrame, Request, Response, parse_envelope
from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent
from butler_runtime.api.messages import ModelResponse
from conftest import load_fixtures

VALID = load_fixtures("valid")
INVALID = load_fixtures("invalid")


def test_fixtures_exist() -> None:
    assert len(VALID) >= 10
    assert len(INVALID) >= 10


@pytest.mark.parametrize(("name", "frame"), VALID, ids=[n for n, _ in VALID])
def test_valid_fixture_parses(name: str, frame: dict) -> None:
    envelope = parse_envelope(frame)
    assert isinstance(envelope, Request | Response | ErrorFrame | EventFrame)


@pytest.mark.parametrize(("name", "frame"), INVALID, ids=[n for n, _ in INVALID])
def test_invalid_fixture_rejected(name: str, frame: dict) -> None:
    with pytest.raises(RuntimeFault) as info:
        parse_envelope(frame)
    assert info.value.code in {ErrorCode.INVALID_REQUEST, ErrorCode.UNSUPPORTED_VERSION}


def test_wrong_version_is_unsupported_version() -> None:
    frame = dict(VALID[0][1], protocolVersion=2)
    with pytest.raises(RuntimeFault) as info:
        parse_envelope(frame)
    assert info.value.code is ErrorCode.UNSUPPORTED_VERSION


@pytest.mark.parametrize(("name", "frame"), VALID, ids=[n for n, _ in VALID])
def test_valid_fixture_round_trips(name: str, frame: dict) -> None:
    envelope = parse_envelope(frame)
    if isinstance(envelope, Request):
        assert envelope.params.to_wire() == frame["params"] or name.startswith("generate")
    if isinstance(envelope, EventFrame) and isinstance(envelope.event, DoneEvent):
        assert envelope.event.to_wire() == frame["event"]


def test_generate_request_round_trips_exactly() -> None:
    frame = dict(VALID)["generate_request"]
    envelope = parse_envelope(frame)
    assert isinstance(envelope, Request)
    assert envelope.params.to_wire() == frame["params"]


def test_response_round_trips_with_nullable_fields() -> None:
    frame = dict(VALID)["generate_result"]
    response = ModelResponse.model_validate(frame["result"]["response"], by_alias=True, by_name=False)
    assert response.to_wire() == frame["result"]["response"]


def test_non_object_frame_rejected() -> None:
    with pytest.raises(RuntimeFault):
        parse_envelope(["not", "an", "object"])
