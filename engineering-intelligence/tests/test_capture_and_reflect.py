from pathlib import Path

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.capture_experience import capture_guard_denial, capture_hook_event, prune
from butler_intelligence.application.evaluate_agent import session_health
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.reflect_session import reflect
from butler_intelligence.domain.experience import ExperienceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from conftest import FakeClock, make_candidate


def tool_payload(root: Path, command: str = "", ok: bool = True, stdout: str = "", **extra) -> dict:
    tool_input = {"command": command} if command else {"file_path": str(root / "core/chrome/a.ts")}
    return {
        "session_id": "s1",
        "hook_event_name": "PostToolUse",
        "tool_name": "Bash" if command else "Edit",
        "tool_input": tool_input,
        "tool_response": {"stdout": stdout, "exit_code": 0 if ok else 1},
        **extra,
    }


def test_tool_capture_stores_metadata_only(ws: Workspace) -> None:
    root = ws.config.project_root
    payload = tool_payload(root)
    payload["tool_input"]["content"] = "SECRET SOURCE CODE"
    [exp] = capture_hook_event(ws, payload)
    assert exp.kind is ExperienceKind.TOOL_USE
    assert exp.attr("path") == "core/chrome/a.ts"
    stored = ws.experiences.for_session("s1")[0]
    assert "SECRET SOURCE CODE" not in repr(stored)


def test_failed_test_command_derives_test_result(ws: Workspace) -> None:
    out = "==== 2 failed, 10 passed in 0.3s ===="
    exps = capture_hook_event(ws, tool_payload(ws.config.project_root, "bun run test", ok=False, stdout=out))
    assert [e.kind for e in exps] == [ExperienceKind.TOOL_FAILURE, ExperienceKind.TEST_RESULT]
    assert exps[1].attr("status") == "failed" and exps[1].attr("failed") == "2"
    assert "passed in" not in repr(ws.experiences.for_session("s1"))  # raw output not stored


def test_failure_event_and_lifecycle_events(ws: Workspace) -> None:
    payload = tool_payload(ws.config.project_root, "ls", hook_event_name="PostToolUseFailure")
    assert capture_hook_event(ws, payload)[0].kind is ExperienceKind.TOOL_FAILURE
    prompt = {"session_id": "s1", "hook_event_name": "UserPromptSubmit", "prompt": "key sk-" + "ant-" + "x" * 20}
    [exp] = capture_hook_event(ws, prompt)
    assert exp.kind is ExperienceKind.PROMPT and "sk-ant" not in exp.summary
    assert capture_hook_event(ws, {"hook_event_name": "Notification"}) == []
    [start] = capture_hook_event(ws, {"hook_event_name": "SessionStart", "source": "startup"})
    assert start.session_id == "unknown-session" and start.attr("source") == "startup"


def test_reflection_proposes_regression_and_pitfalls(ws: Workspace) -> None:
    root = ws.config.project_root
    capture_hook_event(ws, tool_payload(root, "bun run test", ok=False, stdout="1 failed, 3 passed"))
    capture_hook_event(ws, tool_payload(root, "bun run test", ok=True, stdout="4 passed"))
    capture_hook_event(ws, tool_payload(root, "make broken", ok=False))
    capture_hook_event(ws, tool_payload(root, "make broken", ok=False))
    payload = tool_payload(root)
    capture_guard_denial(ws, payload, "[Chrome guardrail] eval forbidden")
    capture_guard_denial(ws, payload, "[Chrome guardrail] eval forbidden")
    r = reflect(ws, "s1")
    keys = {ws.candidates.get(cid).key for cid in r.candidate_ids}
    assert keys == {
        "regression/bun-run-test",
        "pitfall/guard-chrome-guardrail-eval-forbidden",
        "pitfall/command-make-broken",
    }
    assert all(ws.candidates.get(cid).proposed_by == "agent:session-reflection" for cid in r.candidate_ids)
    assert ws.knowledge.active() == []  # reflection never approves
    assert r.failure_count == 6 and r.files_touched == ("core/chrome/a.ts",)
    assert ws.reflections.latest("s1").id == r.id
    assert ws.reflections.latest().id == r.id
    # Re-reflection is idempotent for pending candidates.
    assert set(reflect(ws, "s1").candidate_ids) == set(r.candidate_ids)


def test_reflection_skips_keys_humans_already_captured(ws: Workspace) -> None:
    approve(
        ws,
        propose(ws, make_candidate(key="pitfall/command-make-broken", kind=KnowledgeKind.PITFALL)).id,
        "alex",
        "known issue",
    )
    root = ws.config.project_root
    capture_hook_event(ws, tool_payload(root, "make broken", ok=False))
    capture_hook_event(ws, tool_payload(root, "make broken", ok=False))
    assert reflect(ws, "s1").candidate_ids == ()
    assert reflect(ws, "s1", propose_candidates=False).candidate_ids == ()
    assert ws.reflections.latest("missing") is None


def test_health_and_prune(ws: Workspace, clock: FakeClock) -> None:
    root = ws.config.project_root
    capture_hook_event(ws, tool_payload(root))
    capture_hook_event(ws, tool_payload(root, "pytest", ok=False, stdout="1 failed"))
    health = session_health(ws, "s1")
    assert health["tool_calls"] == 2 and health["tool_failure_rate"] == 0.5
    assert health["test_runs"] == 1 and health["test_pass_rate"] == 0.0
    assert session_health(ws)["events"] == 3
    clock.advance(days=31)
    assert prune(ws) == 3
    assert session_health(ws) == {
        "events": 0.0,
        "tool_calls": 0.0,
        "tool_failure_rate": 0.0,
        "guard_denials": 0.0,
        "test_runs": 0.0,
        "test_pass_rate": 0.0,
    }
