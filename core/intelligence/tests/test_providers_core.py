from __future__ import annotations

import json
import random

import pytest

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, StructuredDelta, TextDelta, ToolCallDelta, UsageEvent
from butler_runtime.api.messages import ModelRequest, ToolCallProposal
from butler_runtime.providers.base import CallContext, ModelProvider
from butler_runtime.providers.fake import FakeProvider, FakeScript
from butler_runtime.providers.retry import RetryPolicy, with_retries
from butler_runtime.providers.structured import check_schema, validate_structured

SCHEMA = {
    "type": "object",
    "properties": {"title": {"type": "string"}},
    "required": ["title"],
    "additionalProperties": False,
}


def make_request(text: str = "hello there", **extra) -> ModelRequest:
    return ModelRequest.model_validate(
        {
            "requestId": "req-1",
            "modelProfile": "chat.default",
            "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
            **extra,
        }
    )


CTX = CallContext(model="fake-1", max_output_tokens=100)


async def collect(stream) -> list:
    return [event async for event in stream]


# --- fake provider -------------------------------------------------------------------------


def test_fake_provider_satisfies_protocol() -> None:
    assert isinstance(FakeProvider(), ModelProvider)


async def test_fake_generate_echoes_last_user_text() -> None:
    response = await FakeProvider().generate(make_request("plan my day"), CTX)
    assert response.content == "You said: plan my day"
    assert response.finish_reason == "stop"
    assert response.provider == "fake"


async def test_fake_stream_concatenates_to_content_and_ends_with_done() -> None:
    events = await collect(FakeProvider().stream(make_request("a b c"), CTX))
    text = "".join(e.text for e in events if isinstance(e, TextDelta))
    assert isinstance(events[-1], DoneEvent)
    assert isinstance(events[-2], UsageEvent)
    assert text == events[-1].response.content == "You said: a b c"


async def test_fake_fault_directive_raises_typed_fault() -> None:
    with pytest.raises(RuntimeFault) as info:
        await collect(FakeProvider().stream(make_request("#fault:provider_rate_limited"), CTX))
    assert info.value.code is ErrorCode.PROVIDER_RATE_LIMITED
    with pytest.raises(RuntimeFault):
        await FakeProvider().generate(make_request("#fault:timeout"), CTX)


async def test_fake_tool_directive_proposes_a_call() -> None:
    events = await collect(FakeProvider().stream(make_request("#tool:memory.search weekly"), CTX))
    deltas = [e for e in events if isinstance(e, ToolCallDelta)]
    assert deltas and deltas[0].name == "memory.search"
    done = events[-1]
    assert done.response.finish_reason == "tool_use"
    assert done.response.tool_calls[0].arguments == {"query": "weekly"}


async def test_fake_structured_output_is_validated() -> None:
    provider = FakeProvider(FakeScript(structured=json.dumps({"title": "Plan"})))
    request = make_request(responseSchema=SCHEMA)
    response = await provider.generate(request, CTX)
    assert response.structured_output == {"title": "Plan"}
    assert response.content is None
    events = await collect(provider.stream(request, CTX))
    assert "".join(e.json_delta for e in events if isinstance(e, StructuredDelta)) == '{"title": "Plan"}'


async def test_fake_structured_violation_never_passes_through() -> None:
    provider = FakeProvider(FakeScript(structured=json.dumps({"title": 3})))
    with pytest.raises(RuntimeFault) as info:
        await provider.generate(make_request(responseSchema=SCHEMA), CTX)
    assert info.value.code is ErrorCode.SCHEMA_VIOLATION


async def test_fake_script_tool_calls_and_capabilities() -> None:
    call = ToolCallProposal(id="c1", name="goals.create", arguments={"title": "x"})
    response = await FakeProvider(FakeScript(tool_calls=(call,))).generate(make_request(), CTX)
    assert response.tool_calls == (call,)
    caps = FakeProvider().capabilities("fake-1")
    assert caps.streaming and caps.tool_calling and not caps.vision


# --- structured ----------------------------------------------------------------------------


@pytest.mark.parametrize("text", [None, "", "not json", "[1,2]", '{"title": 1}', '{"title": "x", "extra": 1}'])
def test_validate_structured_rejects(text) -> None:
    with pytest.raises(RuntimeFault) as info:
        validate_structured(text, SCHEMA)
    assert info.value.code is ErrorCode.SCHEMA_VIOLATION


def test_check_schema_rejects_invalid_schema() -> None:
    with pytest.raises(RuntimeFault) as info:
        check_schema({"type": "nonsense"})
    assert info.value.code is ErrorCode.INVALID_REQUEST


# --- retry ---------------------------------------------------------------------------------


async def test_retry_retries_only_retryable_faults_and_is_bounded() -> None:
    calls, sleeps = [], []

    async def flaky() -> str:
        calls.append(1)
        raise RuntimeFault(ErrorCode.PROVIDER_UNAVAILABLE)

    async def fake_sleep(s: float) -> None:
        sleeps.append(s)

    with pytest.raises(RuntimeFault):
        await with_retries(flaky, RetryPolicy(attempts=3), sleep=fake_sleep, rng=random.Random(1))
    assert len(calls) == 3
    assert len(sleeps) == 2
    assert all(0 <= s <= 8 for s in sleeps)


async def test_retry_does_not_retry_auth_and_succeeds_after_transient() -> None:
    attempts = []

    async def auth() -> str:
        attempts.append(1)
        raise RuntimeFault(ErrorCode.PROVIDER_AUTH)

    async def no_sleep(_: float) -> None:
        return None

    with pytest.raises(RuntimeFault):
        await with_retries(auth, RetryPolicy(), sleep=no_sleep)
    assert len(attempts) == 1

    state = {"n": 0}

    async def transient() -> str:
        state["n"] += 1
        if state["n"] == 1:
            raise RuntimeFault(ErrorCode.PROVIDER_RATE_LIMITED, retry_after_ms=100)
        return "ok"

    assert await with_retries(transient, RetryPolicy(), sleep=no_sleep) == "ok"


def test_retry_after_hint_is_capped() -> None:
    policy = RetryPolicy(max_delay_s=2.0)
    fault = RuntimeFault(ErrorCode.PROVIDER_RATE_LIMITED, retry_after_ms=60_000)
    assert policy.delay_for(0, fault, random.Random()) == 2.0
