"""Frozen process-log catalog v1: activities, object types and their attribute columns.

Never edit this module once released: migration 0002 builds tables from it. A change is a new catalog_v2 plus a
new migration, and `catalog.CURRENT` moves to it.

Activity names are human-readable OCEL `ocel_type` values; `map` is the injective table suffix (`ocel_type_map`).
Event types whose outcome changes the process path (a decision, a failure) are split into one activity per outcome,
so process maps show the path directly instead of hiding it in an attribute.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

SqlType = Literal["TEXT", "INTEGER"]


@dataclass(frozen=True)
class Column:
    name: str
    sql_type: SqlType


@dataclass(frozen=True)
class Activity:
    name: str  # ocel_type, e.g. "Call Model"
    map: str  # ocel_type_map / table suffix, e.g. "CallModel"
    event_type: str  # SupervisorEvent.event_type
    when: tuple[str, str] | None = None  # (payload field, value) selecting this activity, None = always


@dataclass(frozen=True)
class EventFamily:
    event_type: str
    columns: tuple[Column, ...]
    activities: tuple[Activity, ...]


@dataclass(frozen=True)
class ObjectType:
    name: str  # ocel_type, e.g. "Turn"
    map: str
    prefix: str  # object id prefix, e.g. "turn" -> "turn:<id>"
    attributes: tuple[Column, ...]


def _t(*names: str) -> tuple[Column, ...]:
    return tuple(Column(n, "TEXT") for n in names)


def _i(*names: str) -> tuple[Column, ...]:
    return tuple(Column(n, "INTEGER") for n in names)


def _split(event_type: str, field: str, mapping: dict[str, tuple[str, str]]) -> tuple[Activity, ...]:
    return tuple(Activity(name, table, event_type, (field, value)) for value, (name, table) in mapping.items())


TIERS_RETURNED = _i("returned_episodic", "returned_semantic", "returned_procedural")

EVENT_FAMILIES: tuple[EventFamily, ...] = (
    EventFamily(
        "model.call",
        _t("method", "profile", "provider", "model", "model_tier", "prompt_version", "bundle_version", "outcome",
           "error_code")
        + _i("tool_rounds", "source_count", "context_ref_count", "input_tokens", "output_tokens", "cost_micros_usd",
             "latency_ms", "first_event_ms"),
        _split("model.call", "outcome", {
            "ok": ("Call Model", "CallModel"),
            "cancelled": ("Cancel Model Call", "CancelModelCall"),
            "timeout": ("Time Out Model Call", "TimeOutModelCall"),
            "stale": ("Discard Stale Model Call", "DiscardStaleModelCall"),
            "error": ("Fail Model Call", "FailModelCall"),
        }),
    ),
    EventFamily(
        "turn.reflection",
        _t("profile", "model_tier", "prompt_version", "bundle_version", "memory_tiers_queried", "memory_tiers_cited",
           "confidence", "missing", "citation_coverage", "card_status", "lesson_outcome") + TIERS_RETURNED,
        (Activity("Reflect On Turn", "ReflectOnTurn", "turn.reflection"),),
    ),
    EventFamily(
        "user.correction",
        _t("kind", "profile", "model_tier", "bundle_version"),
        _split("user.correction", "kind", {
            "retry": ("Retry Answer", "RetryAnswer"),
            "larger_model": ("Request Larger Model", "RequestLargerModel"),
            "stop": ("Stop Answer", "StopAnswer"),
            "edit_question": ("Edit Question", "EditQuestion"),
        }),
    ),
    EventFamily(
        "lesson.decided",
        _t("decision", "kind") + _i("text_length"),
        _split("lesson.decided", "decision", {
            "approved": ("Approve Lesson", "ApproveLesson"),
            "edited_approved": ("Approve Edited Lesson", "ApproveEditedLesson"),
            "declined": ("Decline Lesson", "DeclineLesson"),
            "deleted": ("Delete Lesson", "DeleteLesson"),
        }),
    ),
    EventFamily(
        "goal.decided",
        _t("decision") + _i("step_count"),
        _split("goal.decided", "decision", {
            "approved": ("Approve Goal", "ApproveGoal"),
            "declined": ("Decline Goal", "DeclineGoal"),
        }),
    ),
    EventFamily(
        "memory.search",
        _t("origin", "tiers_requested") + TIERS_RETURNED + _i("sensitive_dropped"),
        (Activity("Search Memory", "SearchMemory", "memory.search"),),
    ),
    EventFamily(
        "tool.proposal",
        _t("tool", "status"),
        _split("tool.proposal", "status", {
            "executed": ("Run Tool", "RunTool"),
            "awaiting_approval": ("Request Tool Approval", "RequestToolApproval"),
            "deduplicated": ("Skip Duplicate Tool Call", "SkipDuplicateToolCall"),
            "denied": ("Refuse Tool Call", "RefuseToolCall"),
            "not_allowed": ("Refuse Tool Call", "RefuseToolCall"),
            "invalid_arguments": ("Refuse Tool Call", "RefuseToolCall"),
            "no_executor": ("Refuse Tool Call", "RefuseToolCall"),
        }),
    ),
    EventFamily(
        "eval.run",
        _t("suite", "provider", "dataset_version") + _i("score_bp", "cases", "passed"),
        (Activity("Run Eval", "RunEval", "eval.run"),),
    ),
    EventFamily(
        "approval.decided",
        _t("proposal_id", "decision", "approval_class") + _i("proposal_version"),
        _split("approval.decided", "decision", {
            "approved": ("Approve Proposal", "ApproveProposal"),
            "rejected": ("Reject Proposal", "RejectProposal"),
            "changes_requested": ("Request Proposal Changes", "RequestProposalChanges"),
        }),
    ),
    EventFamily(
        "deployment.recorded",
        _t("deployment_id", "proposal_id", "action", "trigger", "bundle_version", "previous_bundle_version"),
        _split("deployment.recorded", "action", {
            "promote": ("Promote Bundle", "PromoteBundle"),
            "rollback": ("Roll Back Bundle", "RollBackBundle"),
        }),
    ),
)

OBJECT_TYPES: tuple[ObjectType, ...] = (
    ObjectType("Session", "Session", "session", ()),
    ObjectType("Turn", "Turn", "turn", ()),
    ObjectType("Conversation", "Conversation", "conversation", ()),
    ObjectType("Lesson", "Lesson", "lesson", _t("kind", "status")),
    ObjectType("Goal", "Goal", "goal", _t("status") + _i("step_count")),
    ObjectType("Profile", "Profile", "profile", _t("family")),
    ObjectType("Model", "Model", "model", _t("provider")),
    ObjectType("Prompt Version", "PromptVersion", "prompt", _t("family")),
    ObjectType("Bundle", "Bundle", "bundle", _t("status")),
    ObjectType("Proposal", "Proposal", "proposal", _t("approval_class", "status") + _i("version")),
    ObjectType("Deployment", "Deployment", "deployment", _t("action", "trigger")),
    ObjectType("Tool", "Tool", "tool", ()),
    ObjectType("Eval Suite", "EvalSuite", "suite", _i("score_bp", "passed")),
    ObjectType("Dataset", "Dataset", "dataset", ()),
)

def _distinct_activities() -> tuple[Activity, ...]:
    """One entry per activity table, in first-seen order (several outcomes can share one activity)."""
    seen: dict[str, Activity] = {}
    for family in EVENT_FAMILIES:
        for activity in family.activities:
            seen.setdefault(activity.map, activity)
    return tuple(seen.values())


ACTIVITIES: tuple[Activity, ...] = _distinct_activities()
FAMILY_BY_EVENT_TYPE: dict[str, EventFamily] = {f.event_type: f for f in EVENT_FAMILIES}
