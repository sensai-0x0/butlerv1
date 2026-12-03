"""P5: context from Butler's memory (host.memory.search) and tool proposals (host.tool.propose)."""

from __future__ import annotations

import json
from typing import Any

import pytest

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, TextDelta
from butler_runtime.api.messages import ModelRequest, ModelResponse, ToolCallProposal, ToolResultPart, Usage
from butler_runtime.api.methods import MemoryItem, MemorySearchResult, ToolProposeResult
from butler_runtime.api.server import RuntimeServer
from butler_runtime.orchestration.tool_coordinator import MAX_TOOL_ROUNDS, resolve_round
from butler_runtime.providers.base import CallContext, CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.context_builder import MAX_CONTEXT_CHARS, assemble, select, wants_context
from butler_runtime.runtime.intelligence import AdvertisedHost, CredentialsOnlyHost, IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelRouter
from support import HELLO, MemorySink, generate_frame, send

TOOLS = [{"name": "memory.search", "description": "Search memory", "inputSchema": {"type": "object"}}]


def req(text: str = "what did we decide about pricing?", profile: str = "chat.default", **extra: Any) -> ModelRequest:
    return ModelRequest.model_validate({"requestId": "r1", "modelProfile": profile,
                                        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
                                        **extra})


def item(i: int, sensitive: bool = False, size: int = 100) -> MemoryItem:
    return MemoryItem(id=f"m{i}", snippet=f"fact {i} " + "x" * size, source_ref=f"note:{i}",
                      sensitivity="sensitive" if sensitive else "normal", title=f"Note {i}")


async def creds(_: str) -> str:
    return "unused"


class FakeHost:
    def __init__(self, items: tuple[MemoryItem, ...] = (), tool_status: str = "executed", fail: bool = False) -> None:
        self.items, self.tool_status, self.fail = items, tool_status, fail
        self.searches: list[tuple[str, int]] = []
        self.proposals: list[ToolCallProposal] = []
        self.credentials = creds

    async def memory_search(self, query: str, limit: int, tiers=None) -> MemorySearchResult:
        self.searches.append((query, limit))
        if self.fail:
            raise RuntimeFault(ErrorCode.POLICY_DENIED)
        return MemorySearchResult(items=self.items)

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        self.proposals.append(call)
        output = {"hits": 2} if self.tool_status == "executed" else None
        return ToolProposeResult(status=self.tool_status, output=output)


class ToolThenAnswer(FakeProvider):
    """Proposes one memory.search call, then answers once it sees the tool result."""

    def __init__(self, rounds_of_tools: int = 1) -> None:
        super().__init__()
        self.rounds_of_tools = rounds_of_tools
        self.seen: list[ModelRequest] = []

    def _respond(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        self.seen.append(request)
        results = sum(isinstance(p, ToolResultPart) for m in request.messages for p in m.content)
        calls = (ToolCallProposal(id=f"t{results}", name="memory.search", arguments={"q": "x"}),) \
            if results < self.rounds_of_tools else ()
        return ModelResponse(request_id=request.request_id, content=None if calls else "Done.", structured_output=None,
                             tool_calls=calls, finish_reason="tool_use" if calls else "stop",
                             usage=Usage(input_tokens=10, output_tokens=2), provider="fake", model=ctx.model)

    async def generate(self, request, ctx):
        return self._respond(request, ctx)

    async def stream(self, request, ctx):
        response = self._respond(request, ctx)
        if response.content:
            yield TextDelta(text=response.content)
        yield DoneEvent(response=response)


def service(provider: FakeProvider | None = None) -> IntelligenceService:
    return IntelligenceService(ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": provider or FakeProvider()}),
                                           tiers=FAKE_TIERS))


# --- context ---------------------------------------------------------------------------------------


def test_context_is_for_chat_and_reason_unless_overridden() -> None:
    assert wants_context(req()) and wants_context(req(profile="reason.deep"))
    assert not wants_context(req(profile="summarize.fast"))
    assert not wants_context(req(metadata={"useContext": False}))
    assert wants_context(req(profile="draft.standard", metadata={"useContext": True}))
    # The Supervisor never reads product memory, whatever the caller asks (ADR-0020).
    assert not wants_context(req(profile="supervise.reflect", metadata={"useContext": True}))


def test_select_drops_sensitive_dedupes_and_caps() -> None:
    items = (item(1), item(2, sensitive=True), item(1), *[item(i, size=1_900) for i in range(3, 9)])
    chosen = select(items, include_sensitive=False)
    assert [c.id for c in chosen][:1] == ["m1"] and "m2" not in [c.id for c in chosen]
    assert sum(len(c.snippet) for c in chosen) <= MAX_CONTEXT_CHARS
    assert "m2" in [c.id for c in select(items, include_sensitive=True)]


async def test_assemble_renders_numbered_sources_and_survives_failures() -> None:
    host = FakeHost(items=(item(1), item(2)))
    package = await assemble(req(), host.memory_search)
    assert package.block.startswith("Context from Butler") and "[1] Note 1" in package.block
    assert [s.source_ref for s in package.sources] == ["note:1", "note:2"]
    assert host.searches == [("what did we decide about pricing?", 12)]
    assert (await assemble(req(), FakeHost(fail=True).memory_search)).sources == ()
    assert (await assemble(req(profile="summarize.fast"), host.memory_search)).sources == ()


async def test_service_injects_context_and_reports_sources() -> None:
    host = FakeHost(items=(item(1),))
    prepared = await service().prepare(req(), host)
    assert "fact 1" in prepared.request.instructions and prepared.sources[0].title == "Note 1"
    response = await service().generate(req(), host)
    assert response.sources[0].source_ref == "note:1" and response.tier == "fast"
    wire = response.to_wire()
    assert wire["sources"] == [{"id": "m1", "sourceRef": "note:1", "title": "Note 1", "memoryTier": "semantic"}]
    assert wire["tier"] == "fast"


# --- tools -----------------------------------------------------------------------------------------


async def test_resolve_round_builds_call_and_result_turns() -> None:
    response = ModelResponse(request_id="r", content="Let me look.", structured_output=None,
                             tool_calls=(ToolCallProposal(id="t1", name="memory.search", arguments={"q": "a"}),),
                             finish_reason="tool_use", usage=Usage(input_tokens=1, output_tokens=1),
                             provider="fake", model="m")
    host = FakeHost(tool_status="awaiting_approval")
    assistant, results = await resolve_round(response, host.tool_propose)
    assert [p.type for p in assistant.content] == ["text", "tool_call"]
    payload = json.loads(results.content[0].content)
    assert payload["status"] == "awaiting_approval" and "approve" in payload["note"]
    assert not results.content[0].is_error
    _, denied = await resolve_round(response, CredentialsOnlyHost(creds).tool_propose)
    assert denied.content[0].is_error and json.loads(denied.content[0].content)["reason"] == "policy_denied"
    _, none = await resolve_round(response, None)
    assert none.content[0].is_error


@pytest.mark.parametrize("streaming", [False, True])
async def test_tool_loop_resolves_through_host_then_answers(streaming: bool) -> None:
    provider = ToolThenAnswer()
    host = FakeHost()
    request = req(tools=TOOLS)
    if streaming:
        events = [e async for e in service(provider).stream(request, host)]
        response = events[-1].response
        assert isinstance(events[-1], DoneEvent)
    else:
        response = await service(provider).generate(request, host)
    assert response.content == "Done." and response.tool_rounds == 1
    assert response.usage.input_tokens == 20  # both rounds counted
    assert [c.name for c in host.proposals] == ["memory.search"]
    second = provider.seen[-1].messages
    assert second[-2].role == "assistant" and second[-1].content[0].type == "tool_result"


async def test_tool_loop_is_bounded() -> None:
    provider = ToolThenAnswer(rounds_of_tools=99)
    response = await service(provider).generate(req(tools=TOOLS), FakeHost())
    assert response.tool_rounds == MAX_TOOL_ROUNDS and len(provider.seen) == MAX_TOOL_ROUNDS + 1


async def test_unadvertised_host_features_are_refused_locally() -> None:
    host = AdvertisedHost(FakeHost(items=(item(1),)), frozenset())
    with pytest.raises(RuntimeFault):
        await host.memory_search("q", 1)
    with pytest.raises(RuntimeFault):
        await host.tool_propose(ToolCallProposal(id="t", name="memory.search", arguments={}))
    response = await service().generate(req(), host)
    assert response.sources is None


# --- over the protocol -------------------------------------------------------------------------------


async def test_host_features_enable_memory_and_tools_over_frames() -> None:
    frames = MemorySink()
    provider = ToolThenAnswer()
    server = RuntimeServer(ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": provider}), tiers=FAKE_TIERS),
                           frames)
    hello = dict(HELLO, params=dict(HELLO["params"], hostFeatures=["memory.search", "tool.propose"]))
    await send(server, hello)
    frame = generate_frame("s1", "what did we decide?")
    frame["params"]["request"]["tools"] = TOOLS
    await send(server, frame)
    search = await frames.wait_for(lambda f: f.get("method") == "host.memory.search")
    await send(server, {"protocolVersion": 1, "id": "h1", "inReplyTo": search["id"], "result": {"items": [
        {"id": "m1", "snippet": "We chose annual pricing.", "sourceRef": "note:abc", "sensitivity": "normal",
         "title": "Pricing"}]}})
    propose = await frames.wait_for(lambda f: f.get("method") == "host.tool.propose")
    assert propose["params"]["name"] == "memory.search"
    # Both host calls name the model request they serve, so Butler can join them to the turn (S4).
    assert search["params"]["requestId"] == propose["params"]["requestId"] == "r-s1"
    await send(server, {"protocolVersion": 1, "id": "h2", "inReplyTo": propose["id"],
                        "result": {"status": "executed", "output": {"hits": 1}}})
    result = await frames.wait_for(lambda f: f.get("inReplyTo") == "s1" and "result" in f)
    response = result["result"]["response"]
    assert response["sources"] == [{"id": "m1", "sourceRef": "note:abc", "title": "Pricing", "memoryTier": "semantic"}]
    assert response["toolRounds"] == 1 and response["content"] == "Done."
    assert "We chose annual pricing." in provider.seen[0].instructions


async def test_host_calls_outside_a_model_call_carry_no_request_id() -> None:
    from butler_runtime.api.call_context import current_request_id
    from butler_runtime.api.methods import MemorySearchParams

    assert current_request_id.get() is None
    assert "requestId" not in MemorySearchParams(query="q", limit=1).to_wire()
    token = current_request_id.set("r-9")
    try:
        params = MemorySearchParams(query="q", limit=1, request_id=current_request_id.get())
        assert params.to_wire()["requestId"] == "r-9"
    finally:
        current_request_id.reset(token)


async def test_supervise_reflect_answers_structured_with_the_fake_provider() -> None:
    schema = {"type": "object", "required": ["observations", "failures"], "additionalProperties": False,
              "properties": {"observations": {"type": "array"}, "failures": {"type": "array"}}}
    service = IntelligenceService(ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}),
                                              tiers=FAKE_TIERS))
    request = ModelRequest.model_validate({"requestId": "sup-1", "modelProfile": "supervise.reflect",
                                           "messages": [{"role": "user", "content": [{"type": "text", "text": "{}"}]}],
                                           "responseSchema": schema})
    response = await service.generate(request, FakeHost())
    assert response.structured_output == {"observations": [], "failures": []}
    assert response.tier == "standard" and response.prompt_version == "supervise-v1"
