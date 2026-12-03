"""Engineering episodes as an OCEL 2.0 object-centric event log (ocel-standard.org), for process mining later.

A pure projection: events are episodes, objects are the things they involve (sessions, tools, files, test
suites, tasks, decisions, hypotheses, knowledge), and qualifiers say how. Identifiers are deterministic UUIDs
(md5 of "kind:key"), so this projection and the Postgres views in migration 0007 agree exactly. Only shape
crosses into the log: names, repo-relative paths and ids — never content.
"""

from __future__ import annotations

import hashlib
import uuid
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from datetime import datetime

from .experience import Experience, ExperienceKind
from .task import Task

ACTIVITIES: dict[ExperienceKind, tuple[str, str]] = {
    kind: (kind.value.replace("_", " ").title(), kind.value.replace("_", " ").title().replace(" ", ""))
    for kind in ExperienceKind
}
OBJECT_TYPES: dict[str, tuple[str, str]] = {
    "session": ("Session", "Session"),
    "tool": ("Tool", "Tool"),
    "file": ("File", "File"),
    "suite": ("Test Suite", "TestSuite"),
    "task": ("Task", "Task"),
    "decision": ("Decision", "Decision"),
    "hypothesis": ("Hypothesis", "Hypothesis"),
    "knowledge": ("Knowledge", "Knowledge"),
}
# Episode attribute -> (object kind, qualifier). Order is the order relations are emitted.
ATTRIBUTE_OBJECTS: tuple[tuple[str, str, str], ...] = (
    ("tool", "tool", "uses"),
    ("path", "file", "touches"),
    ("suite", "suite", "runs"),
    ("task_id", "task", "updates"),
    ("decision_id", "decision", "decides"),
)


def object_id(kind: str, key: str) -> str:
    """Deterministic UUID shared with SQL: md5('kind:key')::uuid."""
    return str(uuid.UUID(hex=hashlib.md5(f"{kind}:{key}".encode(), usedforsecurity=False).hexdigest()))


def event_id(ref: str) -> str:
    return object_id("event", ref)


@dataclass(frozen=True, slots=True)
class OcelEvent:
    id: str
    kind: ExperienceKind
    time: datetime
    source: str
    status: str


@dataclass(frozen=True, slots=True)
class OcelObject:
    id: str
    kind: str
    label: str


@dataclass(frozen=True, slots=True)
class OcelLog:
    events: tuple[OcelEvent, ...]
    objects: tuple[OcelObject, ...]
    event_objects: frozenset[tuple[str, str, str]]  # (event id, object id, qualifier)
    object_objects: frozenset[tuple[str, str, str]]  # (source object id, target object id, qualifier)


@dataclass(frozen=True, slots=True)
class EvidenceRelation:
    episode_ref: str
    target_kind: str  # "hypothesis" | "knowledge"
    target_ref: str
    relation: str  # "evidence_for" | "evidence_against"


def project(
    episodes: Sequence[Experience],
    evidence: Iterable[EvidenceRelation] = (),
    tasks: Iterable[Task] = (),
    promotions: Iterable[tuple[str, str]] = (),
) -> OcelLog:
    """Build the log. `promotions` are (hypothesis ref, knowledge ref) pairs."""
    task_list = list(tasks)
    titles = {t.id: t.title for t in task_list}
    parents = {t.id: t.parent_id for t in task_list if t.parent_id}
    objects: dict[str, OcelObject] = {}
    event_objects: set[tuple[str, str, str]] = set()

    def touch(kind: str, key: str, label: str = "") -> str:
        oid = object_id(kind, key)
        if oid not in objects or (label and objects[oid].label == key):
            objects[oid] = OcelObject(oid, kind, label or key)
        return oid

    events: list[OcelEvent] = []
    for e in episodes:
        eid = event_id(e.id)
        status = e.attr("status") or e.attr("action")
        events.append(OcelEvent(eid, e.kind, e.occurred_at, e.source, status))
        event_objects.add((eid, touch("session", e.session_id), "in_session"))
        for attribute, kind, qualifier in ATTRIBUTE_OBJECTS:
            value = e.attr(attribute)
            if value:
                label = titles.get(value, "") if kind == "task" else e.attr("decision") if kind == "decision" else ""
                event_objects.add((eid, touch(kind, value, label), qualifier))
    for rel in evidence:
        event_objects.add((event_id(rel.episode_ref), touch(rel.target_kind, rel.target_ref), rel.relation))
    object_objects: set[tuple[str, str, str]] = set()
    for child, parent in parents.items():
        object_objects.add(
            (touch("task", child, titles[child]), touch("task", parent, titles.get(parent, "")), "subtask_of")
        )
    for hypothesis, knowledge in promotions:
        object_objects.add((touch("hypothesis", hypothesis), touch("knowledge", knowledge), "promoted_to"))
    return OcelLog(tuple(events), tuple(objects.values()), frozenset(event_objects), frozenset(object_objects))
