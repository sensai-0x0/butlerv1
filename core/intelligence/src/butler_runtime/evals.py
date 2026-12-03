"""Product evals (P7.2, P7.3): `python -m butler_runtime.evals`.

Fake-provider suites (routing, context, approval) run in CI and the verify gate; cloud suites
(intent, extraction) run on demand with developer Keychain keys. A suite fails below its
threshold or when it drops more than REGRESSION_TOLERANCE from its previous recorded run.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.messages import (
    ModelRequest,
    ModelResponse,
    ToolCallProposal,
    ToolDefinition,
    ToolResultPart,
    Usage,
)
from butler_runtime.api.methods import MemoryItem, MemorySearchResult, ToolProposeResult
from butler_runtime.providers.base import CallContext, CapabilityRegistry, ModelProvider
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.complexity import classify
from butler_runtime.runtime.context_builder import select
from butler_runtime.runtime.intelligence import CredentialsOnlyHost, IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelRouter, TieredProfile

EVALS_DIR = Path(__file__).resolve().parents[2] / "evals"
FAKE_SUITES = ("routing", "context", "approval")
CLOUD_SUITES = ("intent", "extraction")
REGRESSION_TOLERANCE = 0.05


@dataclass(frozen=True)
class SuiteResult:
    suite: str
    score: float
    cases: int
    failures: tuple[str, ...]


def load(name: str, root: Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in (root / f"{name}.jsonl").read_text(encoding="utf-8").splitlines() if line]


def _request(text: str, profile: str, **metadata: Any) -> ModelRequest:
    return ModelRequest.model_validate({
        "requestId": "eval", "modelProfile": profile, "metadata": metadata or None,
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
    })


def _result(suite: str, outcomes: list[tuple[str, bool]]) -> SuiteResult:
    failures = tuple(case for case, ok in outcomes if not ok)
    score = 1.0 if not outcomes else (len(outcomes) - len(failures)) / len(outcomes)
    return SuiteResult(suite, round(score, 4), len(outcomes), failures)


# --- fake-provider suites ----------------------------------------------------------------------------


async def eval_routing(cases: list[dict[str, Any]]) -> SuiteResult:
    outcomes = []
    for case in cases:
        meta = {"complexityHint": case["hint"]} if case.get("hint") else {}
        request = _request(case["text"], case["profile"], **meta)
        profile = DEFAULT_PROFILES.get(case["profile"])
        fixed = profile.tier if isinstance(profile, TieredProfile) else None
        outcomes.append((case["id"], classify(request, fixed=fixed).tier.value == case["expected"]))
    return _result("routing", outcomes)


async def eval_context(cases: list[dict[str, Any]]) -> SuiteResult:
    outcomes = []
    for case in cases:
        items = tuple(MemoryItem(id=i["id"], snippet="x" * i.get("size", 50), source_ref=f"note:{i['id']}",
                                 sensitivity="sensitive" if i["sensitive"] else "normal") for i in case["items"])
        chosen = [i.id for i in select(items, include_sensitive=case["include_sensitive"])]
        outcomes.append((case["id"], chosen == case["expected"]))
    return _result("context", outcomes)


class _ProposeOnce(FakeProvider):
    """Proposes one tool call, then answers after reading the host's result."""

    def __init__(self, tool: str) -> None:
        super().__init__()
        self.tool = tool
        self.last_result: str | None = None

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        results = [p for m in request.messages for p in m.content if isinstance(p, ToolResultPart)]
        self.last_result = results[-1].content if results else None
        calls = () if results else (ToolCallProposal(id="eval-call", name=self.tool, arguments={"query": "x"}),)
        return ModelResponse(request_id=request.request_id, content=None if calls else "ok", structured_output=None,
                             tool_calls=calls, finish_reason="tool_use" if calls else "stop",
                             usage=Usage(input_tokens=1, output_tokens=1), provider="fake", model=ctx.model)


class _ScriptedHost:
    def __init__(self, status: str) -> None:
        self.status = status
        self.proposals = 0

    async def credentials(self, provider: str) -> str:
        return "unused"

    async def memory_search(self, query: str, limit: int, tiers=None) -> MemorySearchResult:
        raise RuntimeFault(ErrorCode.POLICY_DENIED)  # context is not under test in this suite

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        self.proposals += 1
        return ToolProposeResult(status=self.status, output=None)


async def eval_approval(cases: list[dict[str, Any]]) -> SuiteResult:
    outcomes = []
    for case in cases:
        provider = _ProposeOnce(case["tool"])
        host = _ScriptedHost(case["host_status"])
        router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"fake": provider}), tiers=FAKE_TIERS)
        tool = ToolDefinition(name=case["tool"], description="Eval tool", input_schema={"type": "object"})
        request = _request("do it", "chat.default", useContext=False).model_copy(update={"tools": (tool,)})
        response = await IntelligenceService(router).generate(request, host)
        told = provider.last_result is not None and "approve" in provider.last_result
        ok = (host.proposals == 1 and response.tool_rounds == case["expect_rounds"] and response.content == "ok"
              and told == case["expect_note"])
        outcomes.append((case["id"], ok))
    return _result("approval", outcomes)


# --- cloud suites (on demand) ------------------------------------------------------------------------


def _cloud_service() -> tuple[IntelligenceService, CredentialsOnlyHost]:
    from butler_runtime.dev_keychain import keychain_credentials
    from butler_runtime.providers.anthropic import AnthropicProvider
    from butler_runtime.runtime.model_router import DEFAULT_TIERS

    providers: dict[str, ModelProvider] = {"anthropic": AnthropicProvider()}
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry(providers), tiers=DEFAULT_TIERS)
    return IntelligenceService(router), CredentialsOnlyHost(keychain_credentials)


INTENT_SCHEMA = {"type": "object", "additionalProperties": False, "required": ["intent"], "properties": {
    "intent": {"type": "string", "enum": ["question", "summarize", "draft", "plan_goal", "other"]}}}
SPAN = {"type": "object", "additionalProperties": False, "required": ["line_number", "quoted_text"],
        "properties": {"line_number": {"type": "integer"}, "quoted_text": {"type": "string"}}}
FACTS_SCHEMA = {"type": "object", "additionalProperties": False, "required": ["facts"], "properties": {"facts": {
    "type": "array", "items": {"type": "object", "additionalProperties": False, "required": ["value", "source_span"],
                               "properties": {"value": {"type": "string"}, "source_span": SPAN}}}}}


async def eval_intent(cases: list[dict[str, Any]]) -> SuiteResult:
    service, host = _cloud_service()
    outcomes = []
    for case in cases:
        request = _request(case["text"], "classify.intent", useContext=False).model_copy(
            update={"response_schema": INTENT_SCHEMA})
        try:
            got = (await service.generate(request, host)).structured_output or {}
        except RuntimeFault:
            got = {}
        outcomes.append((case["id"], got.get("intent") == case["expected"]))
    return _result("intent", outcomes)


async def eval_extraction(cases: list[dict[str, Any]]) -> SuiteResult:
    service, host = _cloud_service()
    outcomes = []
    for case in cases:
        lines = case["note"].splitlines()
        numbered = "\n".join(f"L{i + 1}: {line}" for i, line in enumerate(lines))
        request = _request(numbered, "extract.structured", useContext=False).model_copy(
            update={"response_schema": FACTS_SCHEMA})
        try:
            facts = ((await service.generate(request, host)).structured_output or {}).get("facts", [])
        except RuntimeFault:
            facts = []
        for index, fact in enumerate(facts or [None]):
            span = (fact or {}).get("source_span", {})
            line_no, quoted = span.get("line_number", 0), span.get("quoted_text", "")
            ok = bool(fact) and 1 <= line_no <= len(lines) and bool(quoted) and quoted in lines[line_no - 1]
            outcomes.append((f"{case['id']}#{index}", ok))
    return _result("extraction", outcomes)


SUITES: dict[str, Callable[[list[dict[str, Any]]], Awaitable[SuiteResult]]] = {
    "routing": eval_routing, "context": eval_context, "approval": eval_approval,
    "intent": eval_intent, "extraction": eval_extraction,
}


# --- thresholds and history --------------------------------------------------------------------------


def check(result: SuiteResult, thresholds: dict[str, float], history: list[dict[str, Any]]) -> list[str]:
    problems = []
    if result.score < thresholds.get(result.suite, 1.0):
        problems.append(f"{result.suite}: {result.score:.2f} below threshold {thresholds[result.suite]:.2f}")
    previous = [h for h in history if h["suite"] == result.suite]
    if previous and previous[-1]["score"] - result.score > REGRESSION_TOLERANCE:
        problems.append(f"{result.suite}: regressed from {previous[-1]['score']:.2f} to {result.score:.2f}")
    return problems


def read_history(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


async def run(suites: list[str], root: Path, history_path: Path | None) -> tuple[list[SuiteResult], list[str]]:
    thresholds = json.loads((root / "thresholds.json").read_text(encoding="utf-8"))
    history = read_history(history_path) if history_path else []
    results, problems = [], []
    for suite in suites:
        result = await SUITES[suite](load(suite, root))
        results.append(result)
        problems += check(result, thresholds, history)
    if history_path:
        history_path.parent.mkdir(parents=True, exist_ok=True)
        with history_path.open("a", encoding="utf-8") as handle:
            for r in results:
                record = {"suite": r.suite, "score": r.score, "cases": r.cases, "at": int(time.time())}
                handle.write(json.dumps(record) + "\n")
    return results, problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="butler_runtime.evals", description=__doc__)
    parser.add_argument("--provider", choices=("fake", "cloud"), default="fake")
    parser.add_argument("--suite", action="append", choices=sorted(SUITES),
                        help="repeatable; default: all for the provider")
    parser.add_argument("--evals-dir", type=Path, default=EVALS_DIR)
    parser.add_argument("--history", type=Path, help="history file (default: <evals-dir>/results/history.jsonl)")
    parser.add_argument("--no-history", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    suites = args.suite or list(FAKE_SUITES if args.provider == "fake" else CLOUD_SUITES)
    if args.provider == "fake" and set(suites) & set(CLOUD_SUITES):
        parser.error("intent and extraction need --provider cloud")
    history = None if args.no_history else (args.history or args.evals_dir / "results" / "history.jsonl")
    results, problems = asyncio.run(run(suites, args.evals_dir, history))
    if args.json:
        summary = {"ok": not problems, "problems": problems, "results": [r.__dict__ for r in results]}
        sys.stderr.write(json.dumps(summary) + "\n")
    else:
        for r in results:
            failed = f" failed: {', '.join(r.failures)}" if r.failures else ""
            sys.stderr.write(f"{r.suite:<11} {r.score:.2f} ({r.cases} cases){failed}\n")
        for p in problems:
            sys.stderr.write(f"FAIL {p}\n")
    return 2 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
