"""Complexity-based model selection, prompts, budgeting, and the orchestration service."""

from __future__ import annotations

import json
from typing import Any

import pytest

from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.gemini import GeminiProvider
from butler_runtime.runtime.complexity import DEEP_MIN_INPUT_CHARS, Tier, classify
from butler_runtime.runtime.conversation import fit_to_budget
from butler_runtime.runtime.intelligence import CredentialsOnlyHost, IntelligenceService
from butler_runtime.runtime.model_router import (
    DEFAULT_PROFILES,
    DEFAULT_TIERS,
    FAKE_TIERS,
    ModelChoice,
    ModelRouter,
    Profile,
    TieredProfile,
    load_profiles,
    prefer_fast_provider,
)
from butler_runtime.runtime.prompts import prompt_for_profile, registry


def req(text: str = "hi", profile: str = "chat.default", **extra: Any) -> ModelRequest:
    messages = extra.pop("messages", None) or [{"role": "user", "content": [{"type": "text", "text": text}]}]
    return ModelRequest.model_validate({"requestId": "r", "modelProfile": profile, "messages": messages, **extra})


async def creds(_: str) -> str:
    return "unused"


def cloud_router(enabled: set[str] | None = None, fast: str = "anthropic") -> ModelRouter:
    registry_ = CapabilityRegistry({"anthropic": AnthropicProvider(), "gemini": GeminiProvider()})
    return ModelRouter(DEFAULT_PROFILES, registry_, tiers=prefer_fast_provider(DEFAULT_TIERS, fast),
                       enabled=frozenset(enabled) if enabled is not None else None)


# --- classification --------------------------------------------------------------------------------


@pytest.mark.parametrize(("text", "tier"), [
    ("summarize this paragraph for me please", Tier.FAST),
    ("what's on my calendar?", Tier.FAST),
    ("Can you draft a short note to the team about the offsite agenda?", Tier.STANDARD),
    ("explain this error", Tier.STANDARD),
    ("Help me plan the migration of our billing system to the new provider. " * 8, Tier.DEEP),
])
def test_heuristic_tiers(text: str, tier: Tier) -> None:
    assert classify(req(text)).tier is tier


@pytest.mark.parametrize(("profile", "tier"), [
    ("summarize.fast", Tier.FAST), ("extract.structured", Tier.STANDARD), ("draft.standard", Tier.STANDARD),
    ("critique.standard", Tier.STANDARD), ("reason.deep", Tier.DEEP), ("classify.fast", Tier.FAST),
])
def test_task_families_pick_their_tier(profile: str, tier: Tier) -> None:
    fixed = DEFAULT_PROFILES[profile]
    assert isinstance(fixed, TieredProfile)
    assert classify(req("x", profile), fixed=fixed.tier).tier is tier


def test_summary_family_of_a_huge_input_escalates() -> None:
    decision = classify(req("x" * (DEEP_MIN_INPUT_CHARS + 1), "summarize.auto"))
    assert decision.tier is Tier.STANDARD and "large_input" in decision.reasons


def test_caller_hint_wins_over_everything() -> None:
    decision = classify(req("summarize this", "summarize.fast", metadata={"complexityHint": "deep"}), fixed=Tier.FAST)
    assert decision == decision.__class__(Tier.DEEP, ("caller_hint",))


def test_deep_signals_long_conversations_and_tool_rounds() -> None:
    turns = []
    for i in range(3):
        turns += [{"role": "assistant", "content": [{"type": "tool_call", "id": f"t{i}", "name": "notes.search_notes",
                                                     "arguments": {}}]},
                  {"role": "user", "content": [{"type": "tool_result", "toolCallId": f"t{i}", "content": "[]",
                                                "isError": False}]}]
    tooly = req(messages=[{"role": "user", "content": [{"type": "text", "text": "go"}]}, *turns])
    assert classify(tooly).reasons == ("multi_step_tools",)
    long_chat = req(messages=[{"role": "user" if i % 2 == 0 else "assistant",
                               "content": [{"type": "text", "text": "ok"}]} for i in range(25)])
    assert "long_conversation" in classify(long_chat).reasons


# --- router ----------------------------------------------------------------------------------------


def test_fast_tier_uses_haiku_and_deep_uses_opus_high_effort() -> None:
    router = cloud_router()
    fast = router.resolve("summarize.fast", creds, None, req("summarize"))
    assert (fast.provider.name, fast.context.model, fast.context.effort, fast.context.tier) == (
        "anthropic", "claude-haiku-5-5", "low", "fast")
    deep = router.resolve("reason.deep", creds, None, req("why"))
    assert (deep.context.model, deep.context.effort, deep.context.tier) == ("claude-opus-5-5", "high", "deep")
    standard = router.resolve("extract.structured", creds, None, req("x"))
    assert (standard.context.model, standard.context.effort) == ("claude-opus-5-5", "medium")


def test_gemini_flash_can_serve_the_fast_tier() -> None:
    route = cloud_router(fast="gemini").resolve("summarize.fast", creds, None, req("summarize"))
    assert (route.provider.name, route.context.model) == ("gemini", "gemini-2.5-flash")


def test_only_enabled_providers_are_chosen() -> None:
    only_gemini = cloud_router(enabled={"gemini"})
    assert only_gemini.resolve("reason.deep", creds, None, req("x")).provider.name == "gemini"
    assert only_gemini.resolve("summarize.fast", creds, None, req("x")).context.model == "gemini-2.5-flash"
    only_anthropic = cloud_router(enabled={"anthropic"}, fast="gemini")
    assert only_anthropic.resolve("summarize.fast", creds, None, req("x")).context.model == "claude-haiku-5-5"


def test_a_missing_tier_steps_to_the_nearest_available_one() -> None:
    tiers = {Tier.FAST: (), Tier.STANDARD: (ModelChoice("fake", "fake-standard"),), Tier.DEEP: ()}
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}), tiers=tiers)
    assert router.resolve("summarize.fast", creds, None, req("x")).context.model == "fake-standard"
    assert router.resolve("reason.deep", creds, None, req("x")).context.model == "fake-standard"


def test_router_rejects_unusable_configurations() -> None:
    with pytest.raises(ValueError):
        ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}))  # no tier served
    with pytest.raises(ValueError):
        ModelRouter({"chat": TieredProfile(10)}, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS)
    with pytest.raises(LookupError):
        ModelRouter({"x.y": Profile("missing", "m", 5)}, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS)
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS)
    with pytest.raises(RuntimeFault):
        router.resolve("nope.nope", creds, None, req())


def test_output_tokens_are_capped_by_profile_and_model() -> None:
    router = cloud_router()
    assert router.resolve("summarize.fast", creds, 50, req()).context.max_output_tokens == 50
    assert router.resolve("summarize.fast", creds, 99_999, req()).context.max_output_tokens == 2_000


def test_fixed_profiles_still_work_and_capabilities_cover_tiers() -> None:
    router = ModelRouter({"x.fixed": Profile("fake", "pinned", 10)}, CapabilityRegistry({"fake": FakeProvider()}),
                         tiers=FAKE_TIERS)
    route = router.resolve("x.fixed", creds, None, req())
    assert route.context.model == "pinned" and route.decision is None
    assert {c.model for c in router.capabilities()} >= {"pinned", "fake-fast", "fake-deep"}


def test_load_profiles_with_tiers(tmp_path) -> None:
    path = tmp_path / "profiles.json"
    path.write_text(json.dumps({
        "profiles": {"chat.default": {"tier": "auto", "maxOutputTokens": 100},
                     "x.pinned": {"provider": "fake", "model": "m", "maxOutputTokens": 5, "effort": "low"}},
        "tiers": {t.value: [{"provider": "fake", "model": f"m-{t.value}"}] for t in Tier},
    }))
    profiles, tiers = load_profiles(path)
    assert profiles["chat.default"] == TieredProfile(100, None)
    assert profiles["x.pinned"] == Profile("fake", "m", 5, "low")
    assert tiers[Tier.DEEP] == (ModelChoice("fake", "m-deep"),)
    legacy = tmp_path / "legacy.json"
    legacy.write_text(json.dumps({"chat.default": {"provider": "fake", "model": "m", "maxOutputTokens": 5}}))
    assert load_profiles(legacy)[1] is None
    for bad in ([], {}, {"x.y": {"tier": "huge", "maxOutputTokens": 5}},
                {"x.y": {"provider": "fake", "model": "m", "maxOutputTokens": 0}},
                {"profiles": {"x.y": {"tier": "fast", "maxOutputTokens": 5}}, "tiers": {"fast": []}}):
        path.write_text(json.dumps(bad))
        with pytest.raises(ValueError):
            load_profiles(path)


# --- prompts and budget ----------------------------------------------------------------------------


def test_prompt_registry_has_every_family_and_falls_back_to_chat() -> None:
    assert {"chat", "summarize", "extract", "draft", "critique", "reason", "classify", "plan"} <= set(registry())
    assert prompt_for_profile("plan.goal").version_id == "plan-v1"
    assert prompt_for_profile("summarize.fast").version_id == "summarize-v1"
    assert prompt_for_profile("unknown.thing").version_id == "chat-v1"


def test_budget_keeps_newest_turns_and_whole_tool_pairs() -> None:
    big = "x" * 40_000
    messages = []
    for i in range(6):
        messages += [{"role": "user", "content": [{"type": "text", "text": f"q{i} {big}"}]},
                     {"role": "assistant", "content": [{"type": "tool_call", "id": f"t{i}", "name": "a.b",
                                                        "arguments": {}}]},
                     {"role": "user", "content": [{"type": "tool_result", "toolCallId": f"t{i}", "content": "ok",
                                                   "isError": False}]}]
    request = req(messages=messages)
    fitted = fit_to_budget(request, context_window=32_000, max_output_tokens=4_000)
    assert 0 < len(fitted.messages) < len(messages)
    first = fitted.messages[0]
    assert first.role == "user" and first.content[0].type == "text"  # never starts on a tool result
    assert fitted.messages[-1] == request.messages[-1]
    assert fit_to_budget(req("short"), context_window=None, max_output_tokens=100) == req("short")


def test_budget_always_keeps_the_newest_turn_even_if_too_big() -> None:
    request = req(messages=[{"role": "user", "content": [{"type": "text", "text": "y" * 150_000}] * 2}])
    assert fit_to_budget(request, context_window=8_000, max_output_tokens=1_000).messages == request.messages


# --- service ---------------------------------------------------------------------------------------


async def test_service_applies_prompt_route_and_budget() -> None:
    service = IntelligenceService(ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}),
                                              tiers=FAKE_TIERS))
    host = CredentialsOnlyHost(creds)
    prepared = await service.prepare(req("summarize this", "summarize.fast"), host)
    assert prepared.route.context.model == "fake-fast"
    assert prepared.request.metadata.transaction_id is not None
    assert prepared.request.instructions == prompt_for_profile("summarize.fast").text
    assert prepared.request.metadata.prompt_version == "summarize-v1"
    assert prepared.route.context.prompt_version == "summarize-v1"
    own = await service.prepare(req("hi", instructions="Be terse."), host)
    assert own.request.instructions == "Be terse." and own.route.context.prompt_version == "caller"
    response = await service.generate(req("plan the migration " * 40, "chat.default"), host)
    assert response.model == "fake-deep" and response.tier == "deep" and response.prompt_version == "chat-v1"
