"""Behaviour bundles in the runtime (Supervisor S6, ADR-0022): canonical bytes, validation and their effects."""

from __future__ import annotations

import copy
import json
from pathlib import Path
from typing import Any

import pytest

from butler_runtime.__main__ import build_router, parse_args
from butler_runtime.api.messages import ModelRequest
from butler_runtime.orchestration.retrieval_plan import plan
from butler_runtime.orchestration.turn_supervision import level
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.behaviour import (
    BundleError,
    bundle_version,
    canonical_bytes,
    default_behaviour,
    default_bundle,
    from_document,
    load,
    shipped_models,
)
from butler_runtime.runtime.complexity import Tier
from butler_runtime.runtime.intelligence import IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelRouter
from butler_runtime.runtime.prompts import prompt_for_profile, shipped_versions
from test_context_and_tools import FakeHost


def request(text: str, profile: str = "chat.default", **metadata: Any) -> ModelRequest:
    body: dict[str, Any] = {"requestId": "r-1", "modelProfile": profile,
                            "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}]}
    if metadata:
        body["metadata"] = metadata
    return ModelRequest.model_validate(body)


def write(tmp_path: Path, document: dict[str, Any], *, pretty: bool = False) -> Path:
    path = tmp_path / "bundle.json"
    path.write_bytes(json.dumps(document, indent=2).encode() if pretty else canonical_bytes(document))
    return path


def test_default_bundle_is_the_built_in_behaviour() -> None:
    document = default_bundle()
    behaviour = default_behaviour()
    assert behaviour.version == bundle_version(document) and len(behaviour.version) == 64
    assert set(behaviour.profiles) == set(DEFAULT_PROFILES)
    assert behaviour.prompt_versions["chat"] == "chat-v1" and behaviour.per_tier == 3
    assert behaviour.tiers[Tier.FAST][0].model == "claude-haiku-5-5"


def test_load_refuses_anything_not_exactly_canonical(tmp_path: Path) -> None:
    good = write(tmp_path, default_bundle())
    assert load(good).version == default_behaviour().version
    with pytest.raises(BundleError, match="canonical"):
        load(write(tmp_path, default_bundle(), pretty=True))
    bad_cases = [
        ("prompt_versions", {"chat": "chat-v99"}),
        ("supervision_defaults", {"chat": "always"}),
        ("surprise", True),
        ("tiers", {"fast": []}),
        ("profiles", {"nodot": {"max_output_tokens": 10}}),
        ("retrieval_plan", {"family_tiers": {"chat": ["working"]}}),
    ]
    for key, value in bad_cases:
        document = copy.deepcopy(default_bundle()) | {key: value}
        with pytest.raises(BundleError):
            from_document(document)
    (tmp_path / "junk.json").write_bytes(b"{not json")
    with pytest.raises(BundleError):
        load(tmp_path / "junk.json")


def test_retrieval_and_supervision_follow_the_bundle() -> None:
    document = default_bundle()
    document["retrieval_plan"] |= {"procedural_cues": False, "per_tier_quota": 1,
                                   "family_tiers": {"chat": ["episodic", "semantic", "procedural"]}}
    document["supervision_defaults"] = {"chat": "card"}
    behaviour = from_document(document)
    how = request("how do we usually close the month?")
    default_plan = plan(how)
    tuned = plan(how, behaviour.family_tiers, behaviour.per_tier, procedural_cues=behaviour.procedural_cues)
    assert default_plan.tiers[0] == "procedural" and tuned.tiers[0] == "episodic" and tuned.per_tier == 1
    assert level(request("hi"), behaviour.supervision_defaults) == "card"
    assert level(request("hi", supervision="none"), behaviour.supervision_defaults) == "none"  # the request wins
    assert level(request("hi")) == "reflect"


def test_pinned_prompts_must_be_shipped() -> None:
    assert "chat-v1" in shipped_versions()["chat"]
    assert prompt_for_profile("chat.default", {"chat": "chat-v1"}).version_id == "chat-v1"
    assert prompt_for_profile("chat.default", {"chat": "chat-v404"}).version_id == "chat-v1"  # never trusted blindly


async def test_responses_carry_the_bundle_version() -> None:
    document = default_bundle() | {"supervision_defaults": {"chat": "none"}}
    behaviour = from_document(document)
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS,
                         behaviour=behaviour)
    response = await IntelligenceService(router).generate(request("hello"), FakeHost())
    assert response.bundle_version == behaviour.version != default_behaviour().version
    plain = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS)
    assert (await IntelligenceService(plain).generate(request("hello"), FakeHost())).bundle_version \
        == default_behaviour().version


def test_cli_bundle(tmp_path: Path) -> None:
    document = default_bundle()
    document["profiles"]["chat.default"] = {"max_output_tokens": 9000, "tier": "standard"}
    path = write(tmp_path, document)
    router = build_router(parse_args(["--provider", "fake", "--bundle", str(path)]))
    assert router.behaviour is not None and router.behaviour.version == bundle_version(document)
    assert router.profiles["chat.default"].tier is Tier.STANDARD
    assert router.tiers == FAKE_TIERS  # the fake provider keeps its offline tiers
    profiles = tmp_path / "profiles.json"
    profiles.write_text(json.dumps({"chat.default": {"max_output_tokens": 10, "tier": "fast"}}))
    with pytest.raises(ValueError, match="cannot be combined"):
        build_router(parse_args(["--provider", "fake", "--bundle", str(path), "--profiles", str(profiles)]))


def test_bundles_use_only_shipped_models_and_leave_supervisor_profiles_alone() -> None:
    """Known gaps after Supervisor S9: tier choices are limited to the shipped table, and `supervise.*` profiles
    are fixed (the Supervisor must not tune its own budget or tier through a bundle)."""
    assert ("anthropic", "claude-sonnet-5-5") in shipped_models()  # a profile's preferred model counts
    reordered = default_bundle()
    reordered["tiers"]["fast"] = list(reversed(reordered["tiers"]["fast"]))
    assert from_document(reordered).tiers[Tier.FAST][0].provider == "gemini"
    unshipped = default_bundle()
    unshipped["tiers"]["deep"] = [{"provider": "anthropic", "model": "claude-unreleased-9"}]
    with pytest.raises(BundleError, match="ships with"):
        from_document(unshipped)
    for change in ({"max_output_tokens": 64_000, "tier": "deep"}, None):
        document = default_bundle()
        if change is None:
            del document["profiles"]["supervise.reflect"]
        else:
            document["profiles"]["supervise.reflect"] = change
        with pytest.raises(BundleError, match=r"supervise\.reflect"):
            from_document(document)
    added = default_bundle()
    added["profiles"]["supervise.extra"] = {"max_output_tokens": 10}
    with pytest.raises(BundleError, match="supervise"):
        from_document(added)
