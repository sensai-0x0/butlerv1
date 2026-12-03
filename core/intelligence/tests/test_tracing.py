"""Tracing around model calls, verified with stubs: a recording sink for span behaviour, and a stub
HTTP session behind the real LangSmith client for wire configuration. No network."""

from __future__ import annotations

import json
import logging
import subprocess
import uuid
from datetime import datetime
from pathlib import Path
from typing import Any

import jsonschema
import pytest
import requests

from butler_runtime.__main__ import build_router, build_tracing, parse_args
from butler_runtime.__main__ import main as runtime_main
from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, TextDelta
from butler_runtime.api.messages import ModelRequest
from butler_runtime.api.server import RuntimeServer
from butler_runtime.dev_call import tracing_sink_from_env
from butler_runtime.observability.langsmith_sink import LangSmithSink
from butler_runtime.observability.trace_contract import ModelTraceMetadata
from butler_runtime.observability.tracing import CREDENTIAL_NAME, LangSmithSettings, request_inputs
from butler_runtime.providers.base import CallContext, CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.traced import TracedProvider
from butler_runtime.runtime.model_router import FAKE_PROFILES, FAKE_TIERS, ModelRouter
from support import HELLO, MemorySink, generate_frame, send

PROMPT = "summarise the quarterly board notes"
PLACEHOLDER = "placeholder-not-a-real-credential-0001"
WORKSPACE = "564f905b-013c-41a5-861c-fbce2a96eb54"
CTX = CallContext(model="fake-1", max_output_tokens=100, effort="medium")


def make_request(text: str = PROMPT, **extra: Any) -> ModelRequest:
    return ModelRequest.model_validate({
        "requestId": "req-7", "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
        "metadata": {"promptVersion": "chat-v1", "sessionId": "s-1", "contextRefIds": ["ctx-1"]},
        **extra,
    })


# --- recording sink stub -----------------------------------------------------------------------


class RecordingSpan:
    def __init__(self, record: dict[str, Any]) -> None:
        self.record = record

    def end(self, *, outputs=None, error=None, metadata=None) -> None:
        self.record["ended"] = self.record.get("ended", 0) + 1
        self.record.update(outputs=outputs, error=error, end_metadata=metadata or {})


class RecordingSink:
    def __init__(self, include_content: bool = False, ready: bool = True) -> None:
        self.include_content = include_content
        self.spans: list[dict[str, Any]] = []
        self.flushed = 0
        self.ready = ready

    async def prepare(self) -> bool:
        return self.ready

    def start_llm_span(self, *, name, inputs, metadata, tags, start_time=None):
        record = {"name": name, "inputs": inputs, "metadata": metadata, "tags": tags, "start_time": start_time}
        self.spans.append(record)
        return RecordingSpan(record)

    def flush(self) -> None:
        self.flushed += 1


async def collect(stream) -> list:
    return [event async for event in stream]


async def test_generate_records_one_shape_only_span() -> None:
    sink = RecordingSink()
    response = await TracedProvider(FakeProvider(), sink).generate(make_request(), CTX)
    assert response.content == f"You said: {PROMPT}"
    (span,) = sink.spans
    assert span["name"] == "fake.generate" and span["ended"] == 1 and span["error"] is None
    assert span["metadata"]["ls_provider"] == "fake" and span["metadata"]["ls_model_name"] == "fake-1"
    assert span["metadata"]["profile"] == "chat.default" and span["metadata"]["prompt_version"] == "chat-v1"
    assert span["metadata"]["context_ref_ids"] == ["ctx-1"]
    assert span["metadata"]["content_included"] is False
    assert span["metadata"]["tx_id"] and span["metadata"]["occurred_at"]
    assert span["tags"] == ["butler-runtime", "profile:chat.default", "provider:fake", "model:fake-1"]
    assert span["inputs"] == {"messages": 1, "roles": ["user"], "content_parts": {"text": 1},
                              "has_instructions": False, "tools": [], "structured": False,
                              "max_output_tokens": None}
    usage = response.usage
    assert span["outputs"]["usage_metadata"]["total_tokens"] == usage.input_tokens + usage.output_tokens
    assert span["outputs"]["finish_reason"] == "stop" and "latency_ms" in span["end_metadata"]
    assert PROMPT not in json.dumps(span, default=str) and "You said" not in json.dumps(span, default=str)


async def test_include_content_is_explicit_opt_in() -> None:
    sink = RecordingSink(include_content=True)
    await TracedProvider(FakeProvider(), sink).generate(make_request(), CTX)
    assert PROMPT in json.dumps(sink.spans[0]["inputs"])
    assert "You said" in json.dumps(sink.spans[0]["outputs"])
    assert sink.spans[0]["metadata"]["content_included"] is True


def test_model_trace_metadata_matches_shared_schema() -> None:
    tx_id = uuid.uuid4()
    metadata = ModelTraceMetadata(
        tx_id=tx_id, occurred_at=datetime.now(), request_id="req-7", session_id="s-1",
        method="generate", profile="chat.default", provider="anthropic", model="claude-haiku-5-5",
        tier="fast", effort="low", max_output_tokens=1024, route_reasons=("short_input",), prompt_version="chat-v1",
        context_ref_ids=("ctx-1",), runtime_version="0.1.0", content_included=False,
        ls_provider="anthropic", ls_model_name="claude-haiku-5-5",
    ).to_langsmith()
    schema = json.loads((Path(__file__).resolve().parents[3]
                         / "shared/schemas/runtime/ModelTraceMetadata.schema.json").read_text(encoding="utf-8"))
    jsonschema.validate(instance=metadata, schema=schema, format_checker=jsonschema.FormatChecker())
    assert metadata["tx_id"] == str(tx_id) and metadata["schema_version"] == 1


async def test_callers_transaction_id_is_shared_by_every_span_metadata() -> None:
    transaction_id = str(uuid.uuid4())
    request = ModelRequest.model_validate({
        "requestId": "req-8", "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": PROMPT}]}],
        "metadata": {"transactionId": transaction_id},
    })
    sink = RecordingSink()
    provider = TracedProvider(FakeProvider(), sink)
    await provider.generate(request, CTX)
    await provider.generate(request, CTX)
    assert [span["metadata"]["tx_id"] for span in sink.spans] == [transaction_id, transaction_id]


async def test_generate_fault_marks_span_with_error_code_and_reraises() -> None:
    sink = RecordingSink()
    with pytest.raises(RuntimeFault):
        await TracedProvider(FakeProvider(), sink).generate(make_request("#fault:provider_rate_limited"), CTX)
    assert sink.spans[0]["error"] == "provider_rate_limited" and sink.spans[0]["ended"] == 1


async def test_unexpected_exception_is_labelled_by_class() -> None:
    class Exploding(FakeProvider):
        async def generate(self, request, ctx):
            raise ZeroDivisionError

    sink = RecordingSink()
    with pytest.raises(ZeroDivisionError):
        await TracedProvider(Exploding(), sink).generate(make_request(), CTX)
    assert sink.spans[0]["error"] == "ZeroDivisionError"


async def test_stream_span_has_first_token_latency_and_delta_count() -> None:
    sink = RecordingSink()
    events = await collect(TracedProvider(FakeProvider(), sink).stream(make_request("a b c"), CTX))
    assert isinstance(events[-1], DoneEvent)
    span = sink.spans[0]
    assert span["name"] == "fake.stream" and span["ended"] == 1
    assert span["end_metadata"]["deltas"] == sum(isinstance(e, TextDelta) for e in events)
    assert span["end_metadata"]["first_token_ms"] >= 0


async def test_stream_closed_early_is_recorded_as_cancelled() -> None:
    sink = RecordingSink()
    stream = TracedProvider(FakeProvider(), sink).stream(make_request("a b c d"), CTX)
    await anext(stream)
    await stream.aclose()
    assert sink.spans[0]["error"] == "cancelled" and sink.spans[0]["ended"] == 1


async def test_stream_fault_before_output_is_recorded() -> None:
    sink = RecordingSink()
    with pytest.raises(RuntimeFault):
        await collect(TracedProvider(FakeProvider(), sink).stream(make_request("#fault:timeout"), CTX))
    assert sink.spans[0]["error"] == ErrorCode.TIMEOUT.value


async def test_server_cancel_mid_stream_closes_the_span() -> None:
    sink = RecordingSink()
    provider = TracedProvider(FakeProvider(slow_delay_s=0.05), sink)
    frames = MemorySink()
    server = RuntimeServer(ModelRouter(FAKE_PROFILES, CapabilityRegistry({"fake": provider}), tiers=FAKE_TIERS), frames)
    await send(server, HELLO)
    await send(server, generate_frame("s1", "#slow a b c d e f g h"))
    await frames.wait_for(lambda f: f.get("inReplyTo") == "s1" and "event" in f)
    await send(server, {"protocolVersion": 1, "id": "c", "method": "runtime.cancel", "params": {"targetId": "s1"}})
    await frames.wait_for(lambda f: f.get("inReplyTo") == "s1" and "error" in f)
    assert sink.spans[0]["error"] == "cancelled"


def test_request_inputs_never_include_tool_arguments_or_text() -> None:
    request = ModelRequest.model_validate({
        "requestId": "r", "modelProfile": "chat.default", "instructions": "secret instructions",
        "messages": [
            {"role": "user", "content": [{"type": "text", "text": "hello"}]},
            {"role": "assistant", "content": [{"type": "tool_call", "id": "t", "name": "memory.search",
                                               "arguments": {"query": "private"}}]},
            {"role": "user", "content": [{"type": "tool_result", "toolCallId": "t", "content": "private result",
                                          "isError": False}]},
        ],
        "tools": [{"name": "memory.search", "description": "d", "inputSchema": {"type": "object"}}],
    })
    shaped = json.dumps(request_inputs(request, include_content=False))
    assert "private" not in shaped and "secret instructions" not in shaped and "hello" not in shaped
    assert json.loads(shaped)["content_parts"] == {"text": 1, "tool_call": 1, "tool_result": 1}


async def test_unready_sink_passes_calls_through_untraced() -> None:
    sink = RecordingSink(ready=False)
    provider = TracedProvider(FakeProvider(), sink)
    assert (await provider.generate(make_request(), CTX)).content
    assert isinstance((await collect(provider.stream(make_request(), CTX)))[-1], DoneEvent)
    assert sink.spans == []


# --- settings --------------------------------------------------------------------------------------


def test_settings_defaults_and_have_no_credential_field() -> None:
    settings = LangSmithSettings.create("butler-runtime-test", workspace_id=WORKSPACE)
    assert settings.endpoint == "https://api.smith.langchain.com" and not settings.include_content
    assert not any("key" in f or "credential" in f for f in settings.__dataclass_fields__)


@pytest.mark.parametrize(("kwargs", "match"), [
    ({"project": "bad project!"}, "project"),
    ({"endpoint": "http://api.smith.langchain.com"}, "https"),
    ({"endpoint": "https://api.smith.langchain.com/?x=1"}, "https"),
    ({"workspace_id": "not-a-uuid"}, "UUID"),
])
def test_settings_validation(kwargs: dict, match: str) -> None:
    with pytest.raises(ValueError, match=match):
        LangSmithSettings(**({"project": "p"} | kwargs))


def test_cli_has_no_key_file_option_and_tracing_is_off_by_default() -> None:
    with pytest.raises(SystemExit):
        parse_args(["--provider", "fake", "--langsmith-project", "p", "--langsmith-key-file", "/tmp/k"])
    assert build_tracing(parse_args(["--provider", "fake"])) is None


def test_runtime_refuses_to_start_with_bad_tracing_config() -> None:
    assert runtime_main(["--provider", "fake", "--langsmith-project", "p",
                         "--langsmith-endpoint", "http://insecure.example"]) == 2


async def test_dev_call_tracing_uses_the_keychain_supplier() -> None:
    assert tracing_sink_from_env({}) is None
    asked: list[str] = []

    async def fake_keychain(name: str) -> str:
        asked.append(name)
        return PLACEHOLDER

    sink = tracing_sink_from_env({"BUTLER_RUNTIME_LANGSMITH_PROJECT": "p"}, fake_keychain)
    assert isinstance(sink, LangSmithSink)
    assert await sink.prepare() and asked == [CREDENTIAL_NAME]


def test_dev_call_accepts_standard_langsmith_names() -> None:
    async def fake_keychain(name: str) -> str:
        return PLACEHOLDER

    sink = tracing_sink_from_env({"LANGSMITH_PROJECT": "std-project"}, fake_keychain)
    assert isinstance(sink, LangSmithSink)
    assert sink._settings.project == "std-project"
    prefixed = tracing_sink_from_env(
        {"LANGSMITH_PROJECT": "std-project", "BUTLER_RUNTIME_LANGSMITH_PROJECT": "prefixed"}, fake_keychain
    )
    assert isinstance(prefixed, LangSmithSink) and prefixed._settings.project == "prefixed"
    with pytest.raises(ValueError):
        tracing_sink_from_env({"LANGSMITH_PROJECT": "p", "LANGSMITH_ENDPOINT": "http://insecure.example"},
                              fake_keychain)


# --- real LangSmith client against a stub HTTP session -------------------------------------------


class StubSession(requests.Session):
    """Captures everything the LangSmith SDK would send; answers without any network."""

    def __init__(self, status: int = 200) -> None:
        super().__init__()
        self.calls: list[dict[str, Any]] = []
        self.status = status

    def request(self, method, url, **kwargs):  # type: ignore[override]
        body = kwargs.get("data") or b""
        self.calls.append({"method": method, "url": url, "headers": dict(kwargs.get("headers") or {}),
                           "body": body if isinstance(body, bytes) else str(body).encode()})
        response = requests.Response()
        response.status_code = self.status
        response._content = b"{}"
        response.url = url
        return response

    def bodies(self) -> str:
        return b"".join(call["body"] for call in self.calls).decode("utf-8", "replace")


class HostKeychainStub:
    """Stands in for host.credentials.get backed by the Keychain. Counts lookups."""

    def __init__(self, fail: bool = False) -> None:
        self.calls: list[str] = []
        self.fail = fail

    async def __call__(self, name: str) -> str:
        self.calls.append(name)
        if self.fail:
            raise RuntimeFault(ErrorCode.POLICY_DENIED)
        return PLACEHOLDER


def traced_runtime(session: StubSession, *extra: str, host: HostKeychainStub | None = None
                   ) -> tuple[ModelRouter, Any, HostKeychainStub]:
    args = parse_args(["--provider", "fake", "--langsmith-project", "butler-runtime-test",
                       "--langsmith-workspace-id", WORKSPACE, *extra])
    sink = build_tracing(args, session=session)
    host = host or HostKeychainStub()
    sink.attach_credentials(host)
    return build_router(args, sink), sink, host


async def run_one_stream(router: ModelRouter, text: str = PROMPT) -> list:
    async def no_credentials(_: str) -> str:
        raise AssertionError("fake provider never asks for credentials")

    request = make_request(text)
    route = router.resolve("chat.default", no_credentials, None, request)
    return await collect(route.provider.stream(request, route.context))


async def test_langsmith_client_is_configured_from_settings_and_host_key() -> None:
    session = StubSession()
    router, sink, host = traced_runtime(session)
    events = await run_one_stream(router)
    await run_one_stream(router)
    sink.flush()
    assert isinstance(events[-1], DoneEvent)
    assert host.calls == [CREDENTIAL_NAME]  # fetched once from the host, then held in memory only
    assert session.calls, "the trace was never sent"
    for call in session.calls:
        assert call["url"].startswith("https://api.smith.langchain.com/runs")
        assert call["headers"]["x-api-key"] == PLACEHOLDER
        assert call["headers"]["X-Tenant-Id"] == WORKSPACE
    sent = session.bodies()
    assert "butler-runtime-test" in sent  # project
    assert '"run_type":"llm"' in sent and '"name":"fake.stream"' in sent
    assert '"ls_model_name":"fake-fast"' in sent and '"usage_metadata"' in sent
    assert '"tx_id"' in sent and '"trace_id"' in sent and '"occurred_at"' in sent
    assert '"butler-runtime-0.1.0"' in sent  # pinned revision id, no VCS lookup
    assert PROMPT not in sent and "You said" not in sent  # shape-only by default
    assert PLACEHOLDER not in sent  # the key travels only in the auth header


async def test_include_content_flag_sends_prompt() -> None:
    session = StubSession()
    router, sink, _ = traced_runtime(session, "--langsmith-include-content")
    await run_one_stream(router)
    sink.flush()
    assert PROMPT in session.bodies()


async def test_custom_endpoint_is_used() -> None:
    session = StubSession()
    router, sink, _ = traced_runtime(session, "--langsmith-endpoint", "https://eu.api.smith.langchain.com/")
    await run_one_stream(router)
    sink.flush()
    assert session.calls and all(c["url"].startswith("https://eu.api.smith.langchain.com/runs") for c in session.calls)


async def test_host_denial_turns_tracing_off_without_breaking_calls() -> None:
    session = StubSession()
    host = HostKeychainStub(fail=True)
    router, sink, _ = traced_runtime(session, host=host)
    for _ in range(3):
        assert isinstance((await run_one_stream(router))[-1], DoneEvent)
    sink.flush()
    assert host.calls == [CREDENTIAL_NAME]  # asked once, not on every call
    assert session.calls == []


async def test_tracing_key_requested_over_the_runtime_protocol() -> None:
    """End to end: the runtime asks Butler for Mac (host.credentials.get 'langsmith') for the key."""
    session = StubSession()
    args = parse_args(["--provider", "fake", "--langsmith-project", "butler-runtime-test"])
    sink = build_tracing(args, session=session)
    frames = MemorySink()
    server = RuntimeServer(build_router(args, sink), frames)
    sink.attach_credentials(server.host.credentials)
    await send(server, HELLO)
    await send(server, generate_frame("s1", PROMPT))
    ask = await frames.wait_for(lambda f: f.get("method") == "host.credentials.get")
    assert ask["params"] == {"provider": CREDENTIAL_NAME}
    await send(server, {"protocolVersion": 1, "id": "k1", "inReplyTo": ask["id"],
                        "result": {"provider": CREDENTIAL_NAME, "secret": PLACEHOLDER}})
    await frames.wait_for(lambda f: f.get("inReplyTo") == "s1" and "result" in f)
    sink.flush()
    assert session.calls and session.calls[0]["headers"]["x-api-key"] == PLACEHOLDER


async def test_tracing_never_spawns_processes(monkeypatch: pytest.MonkeyPatch) -> None:
    from langsmith.env import _runtime_env

    monkeypatch.delenv("LANGSMITH_REVISION_ID", raising=False)
    _runtime_env.get_langchain_env_var_metadata.cache_clear()
    _runtime_env._get_default_revision_id.cache_clear()

    def forbidden(*_: Any, **__: Any) -> Any:
        raise AssertionError("tracing must not spawn a subprocess")

    monkeypatch.setattr(subprocess, "Popen", forbidden)
    monkeypatch.setattr(subprocess, "check_output", forbidden)
    monkeypatch.setattr(subprocess, "run", forbidden)
    session = StubSession()
    router, sink, _ = traced_runtime(session)
    await run_one_stream(router)
    sink.flush()
    assert session.calls


async def test_langsmith_outage_never_breaks_model_calls(caplog: pytest.LogCaptureFixture) -> None:
    caplog.set_level(logging.DEBUG)
    session = StubSession(status=503)
    router, sink, _ = traced_runtime(session)
    events = await run_one_stream(router)
    sink.flush()
    assert isinstance(events[-1], DoneEvent)
    assert PLACEHOLDER not in caplog.text


async def test_sink_failures_are_swallowed_and_logged(caplog: pytest.LogCaptureFixture) -> None:
    class BrokenClient:
        def flush(self, timeout: float | None = None) -> None:
            raise RuntimeError("flush failed")

    caplog.set_level(logging.INFO, logger="butler_runtime")
    sink = LangSmithSink(LangSmithSettings.create("p"), client_factory=lambda s, k: BrokenClient())
    sink.attach_credentials(HostKeychainStub())
    response = await TracedProvider(FakeProvider(), sink).generate(make_request(), CTX)  # RunTree.post fails
    sink.flush()
    assert response.content
    assert "tracing_error" in caplog.text and PLACEHOLDER not in caplog.text


async def test_sink_without_credentials_is_not_ready() -> None:
    sink = LangSmithSink(LangSmithSettings.create("p"))
    assert await sink.prepare() is False
    sink.flush()  # no client: a no-op
