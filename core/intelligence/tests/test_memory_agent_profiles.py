"""Profiles for the Supervisor's memory agent (ADR-0027): preferred models, prompt families, no product memory."""

from __future__ import annotations

from typing import Any

from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.behaviour import default_bundle, from_document, merge_profiles
from butler_runtime.runtime.complexity import Tier
from butler_runtime.runtime.context_builder import wants_context
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelChoice, ModelRouter, TieredProfile
from butler_runtime.runtime.prompts import PROFILE_PROMPT_FAMILY, prompt_for_profile, shipped_versions


async def creds(_: str) -> str:
    return "unused"


def request(profile: str, **metadata: Any) -> ModelRequest:
    body: dict[str, Any] = {"requestId": "m-1", "modelProfile": profile,
                            "messages": [{"role": "user", "content": [{"type": "text", "text": "{}"}]}]}
    if metadata:
        body["metadata"] = metadata
    return ModelRequest.model_validate(body)


class NamedFake(FakeProvider):
    def __init__(self, name: str) -> None:
        super().__init__()
        self._name = name

    @property
    def name(self) -> str:  # type: ignore[override]
        return self._name


def test_the_editor_prefers_sonnet_and_falls_back_to_its_tier() -> None:
    tiers = {t: (ModelChoice("fake", f"fake-{t.value}"),) for t in Tier}
    with_anthropic = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider(),
                                                                       "anthropic": NamedFake("anthropic")}),
                                 tiers=tiers)
    edit = with_anthropic.resolve("supervise.memory_edit", creds, None, request("supervise.memory_edit"))
    assert edit.context.model == "claude-sonnet-5-5" and edit.context.tier == "standard"
    fake_only = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS)
    assert fake_only.resolve("supervise.memory_edit", creds, None, request("supervise.memory_edit")).context.model \
        == "fake-standard"  # no Anthropic: the tier decides, so the runtime still starts and answers
    judge = fake_only.resolve("supervise.memory_judge", creds, None, request("supervise.memory_judge"))
    assert judge.context.tier == "deep"


def test_a_bundle_keeps_the_preference() -> None:
    behaviour = from_document(default_bundle())
    merged = merge_profiles(dict(DEFAULT_PROFILES), behaviour.profiles)
    edit = merged["supervise.memory_edit"]
    assert isinstance(edit, TieredProfile) and edit.prefer[0].model == "claude-sonnet-5-5"


def test_each_task_has_its_own_shipped_prompt_and_no_product_memory() -> None:
    shipped = shipped_versions()
    for profile, family in PROFILE_PROMPT_FAMILY.items():
        assert family in shipped, f"{family} prompt is not shipped"
        assert prompt_for_profile(profile).version_id == f"{family}-v1"
        assert not wants_context(request(profile, useContext=True))
    assert prompt_for_profile("supervise.reflect").version_id == "supervise-v1"
    assert default_bundle()["prompt_versions"]["memoryjudge"] == "memoryjudge-v1"
