"""Tracing around model calls, verified with stubs: a recording sink for span behaviour, and a stub
HTTP session behind the real LangSmith client for wire configuration. No network."""

from __future__ import annotations

import json
import logging
import subprocess
from pathlib import Path
from typing import Any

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
from butler_runtime.observability.tracing import LangSmithSettings, request_inputs
from butler_runtime.providers.base import CallContext, CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.traced import TracedProvider
from butler_runtime.runtime.model_router import FAKE_PROFILES, ModelRouter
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
    def __init__(self, include_content: bool = False) -> None:
        self.include_content = include_content
        self.spans: list[dict[str, Any]] = []
        self.flushed = 0

    def start_llm_span(self, *, name, inputs, metadata, tags):
        record = {"name": name, "inputs": inputs, "metadata": metadata, "tags": tags}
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
    assert span["tags"] == ["butler-runtime", "profile:chat.default", "provider:fake"]
    assert span["inputs"] == {"messages": 1, "roles": ["user"], "content_parts": {"text": 1},
                              "has_instructions": False, "tools": [], "structured": False,
                              "max_output_tokens": None}
    usage = response.usage
    assert span["outputs"]["usage_metadata"]["total_tokens"] == usage.input_tokens + usage.output_tokens
    assert span["outputs"]["finish_reason"] == "stop" and "latency_ms" in span["end_metadata"]
    assert PROMPT not in json.dumps(span) and "You said" not in json.dumps(span)


async def test_include_content_is_explicit_opt_in() -> None:
    sink = RecordingSink(include_content=True)
    await TracedProvider(FakeProvider(), sink).generate(make_request(), CTX)
    assert PROMPT in json.dumps(sink.spans[0]["inputs"])
    assert "You said" in json.dumps(sink.spans[0]["outputs"])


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
    server = RuntimeServer(ModelRouter(FAKE_PROFILES, CapabilityRegistry({"fake": provider})), frames)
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


# --- settings ------------------------------------------------------------------------------------


@pytest.fixture
def key_file(tmp_path: Path) -> Path:
    path = tmp_path / "langsmith.key"
    path.write_text(PLACEHOLDER + "\n")
    path.chmod(0o600)
    return path


def test_settings_read_key_file_and_hide_credential_from_repr(key_file: Path) -> None:
    settings = LangSmithSettings.from_key_file("butler-runtime-test", key_file, workspace_id=WORKSPACE)
    assert settings.credential == PLACEHOLDER
    assert PLACEHOLDER not in repr(settings)
    assert settings.endpoint == "https://api.smith.langchain.com" and not settings.include_content


@pytest.mark.parametrize(("kwargs", "match"), [
    ({"project": "bad project!"}, "project"),
    ({"endpoint": "http://api.smith.langchain.com"}, "https"),
    ({"endpoint": "https://api.smith.langchain.com/?x=1"}, "https"),
    ({"workspace_id": "not-a-uuid"}, "UUID"),
    ({"credential": ""}, "empty"),
])
def test_settings_validation(kwargs: dict, match: str) -> None:
    base = {"project": "p", "credential": PLACEHOLDER} | kwargs
    with pytest.raises(ValueError, match=match):
        LangSmithSettings(**base)


def test_key_file_must_be_owner_only(key_file: Path) -> None:
    key_file.chmod(0o644)
    with pytest.raises(PermissionError):
        LangSmithSettings.from_key_file("p", key_file)


def test_cli_requires_project_and_key_file_together(key_file: Path) -> None:
    with pytest.raises(SystemExit):
        parse_args(["--provider", "fake", "--langsmith-project", "p"])
    with pytest.raises(SystemExit):
        parse_args(["--provider", "fake", "--langsmith-key-file", str(key_file)])
    assert build_tracing(parse_args(["--provider", "fake"])) is None


def test_runtime_refuses_to_start_with_bad_tracing_config(tmp_path: Path) -> None:
    missing = tmp_path / "missing.key"
    assert runtime_main(["--provider", "fake", "--langsmith-project", "p", "--langsmith-key-file", str(missing)]) == 2


def test_dev_call_tracing_env_is_all_or_nothing(key_file: Path) -> None:
    assert tracing_sink_from_env({}) is None
    with pytest.raises(ValueError):
        tracing_sink_from_env({"BUTLER_RUNTIME_LANGSMITH_PROJECT": "p"})
    sink = tracing_sink_from_env({"BUTLER_RUNTIME_LANGSMITH_PROJECT": "p",
                                  "BUTLER_RUNTIME_LANGSMITH_KEY_FILE": str(key_file)})
    assert isinstance(sink, LangSmithSink)


# --- real LangSmith client against a stub HTTP session -------------------------------------------


class StubSession(requests.Session):
    """Captures everything the LangSmith SDK would send; answers 200 without any network."""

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


def traced_runtime(key_file: Path, session: StubSession, *extra: str) -> tuple[ModelRouter, Any]:
    args = parse_args(["--provider", "fake", "--langsmith-project", "butler-runtime-test",
                       "--langsmith-key-file", str(key_file), "--langsmith-workspace-id", WORKSPACE, *extra])
    sink = build_tracing(args, session=session)
    return build_router(args, sink), sink


async def run_one_stream(router: ModelRouter, text: str = PROMPT) -> list:
    async def no_credentials(_: str) -> str:
        raise AssertionError("fake provider never asks for credentials")

    route = router.resolve("chat.default", no_credentials, None)
    return await collect(route.provider.stream(make_request(text), route.context))


async def test_langsmith_client_is_configured_from_settings(key_file: Path) -> None:
    session = StubSession()
    router, sink = traced_runtime(key_file, session)
    events = await run_one_stream(router)
    sink.flush()
    assert isinstance(events[-1], DoneEvent)
    assert session.calls, "the trace was never sent"
    for call in session.calls:
        assert call["url"].startswith("https://api.smith.langchain.com/runs")
        assert call["headers"]["x-api-key"] == PLACEHOLDER
        assert call["headers"]["X-Tenant-Id"] == WORKSPACE
    sent = session.bodies()
    assert "butler-runtime-test" in sent  # project
    assert '"run_type":"llm"' in sent and '"name":"fake.stream"' in sent
    assert '"ls_model_name":"fake-1"' in sent and '"usage_metadata"' in sent
    assert '"butler-runtime-0.1.0"' in sent  # pinned revision id instead of `git describe`
    assert PROMPT not in sent and "You said" not in sent  # shape-only by default


async def test_include_content_flag_sends_prompt(key_file: Path) -> None:
    session = StubSession()
    router, sink = traced_runtime(key_file, session, "--langsmith-include-content")
    await run_one_stream(router)
    sink.flush()
    assert PROMPT in session.bodies()


async def test_custom_endpoint_is_used(key_file: Path) -> None:
    session = StubSession()
    router, sink = traced_runtime(key_file, session, "--langsmith-endpoint", "https://eu.api.smith.langchain.com/")
    await run_one_stream(router)
    sink.flush()
    assert session.calls and all(c["url"].startswith("https://eu.api.smith.langchain.com/runs") for c in session.calls)


async def test_tracing_never_spawns_processes(key_file: Path, monkeypatch: pytest.MonkeyPatch) -> None:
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
    router, sink = traced_runtime(key_file, session)
    await run_one_stream(router)
    sink.flush()
    assert session.calls


async def test_langsmith_outage_never_breaks_model_calls(key_file: Path, caplog: pytest.LogCaptureFixture) -> None:
    caplog.set_level(logging.DEBUG)
    session = StubSession(status=503)
    router, sink = traced_runtime(key_file, session)
    events = await run_one_stream(router)
    sink.flush()
    assert isinstance(events[-1], DoneEvent)
    assert PLACEHOLDER not in caplog.text


async def test_sink_failures_are_swallowed_and_logged(key_file: Path, caplog: pytest.LogCaptureFixture) -> None:
    class BrokenClient:
        def flush(self, timeout: float | None = None) -> None:
            raise RuntimeError("flush failed")

    caplog.set_level(logging.INFO, logger="butler_runtime")
    settings = LangSmithSettings.from_key_file("p", key_file)
    sink = LangSmithSink(settings, BrokenClient())
    provider = TracedProvider(FakeProvider(), sink)
    response = await provider.generate(make_request(), CTX)  # RunTree.post on a non-client fails inside the sink
    sink.flush()
    assert response.content
    assert "tracing_error" in caplog.text and PLACEHOLDER not in caplog.text
