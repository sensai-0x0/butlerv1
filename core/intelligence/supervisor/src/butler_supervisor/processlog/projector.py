"""Project one SupervisorEvent into OCEL 2.0 rows: activity, typed attributes, objects, history and O2O links.

Pure functions build the rows (`project`), so they are testable without a database; `write` inserts them
idempotently in the caller's transaction.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from sqlalchemy import Connection, insert, select

from butler_supervisor.processlog.catalog_v1 import FAMILY_BY_EVENT_TYPE, OBJECT_TYPES, Activity
from butler_supervisor.storage.schema import TABLES

EPOCH = "1970-01-01T00:00:00.000000Z"
_OBJECT_MAP = {o.name: o for o in OBJECT_TYPES}
_REF_QUALIFIERS = {"Session": "in session", "Turn": "for turn", "Conversation": "in conversation"}
_REF_TYPES = {"session": "Session", "turn": "Turn", "conversation": "Conversation", "lesson": "Lesson", "goal": "Goal"}


def ocel_time(moment: datetime) -> str:
    return moment.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


@dataclass(frozen=True)
class ObjectLink:
    object_type: str  # OCEL object type name, e.g. "Turn"
    object_id: str  # "<prefix>:<id>"
    qualifier: str
    initial: dict[str, Any] = field(default_factory=dict)  # attribute values at time 0
    changes: dict[str, Any] = field(default_factory=dict)  # attribute values changed by this event


@dataclass(frozen=True)
class Projection:
    event_id: str
    activity: Activity
    time: str
    attributes: dict[str, Any]
    objects: tuple[ObjectLink, ...]
    relations: tuple[tuple[str, str, str], ...]  # (source object id, target object id, qualifier)


def activity_for(event_type: str, payload: dict[str, Any]) -> Activity:
    for activity in FAMILY_BY_EVENT_TYPE[event_type].activities:
        if activity.when is None or payload.get(activity.when[0]) == activity.when[1]:
            return activity
    raise ValueError(f"no activity for {event_type}")  # the contract makes this unreachable


def flatten(event_type: str, payload: dict[str, Any]) -> dict[str, Any]:
    """Payload → one scalar per catalog column (lists comma-joined, tier counts spread, booleans as 0/1)."""
    flat: dict[str, Any] = {}
    for key, value in payload.items():
        if isinstance(value, dict):
            flat.update({f"returned_{tier}": count for tier, count in value.items()})
        elif isinstance(value, list | tuple):
            flat[key] = ",".join(str(v) for v in value)
        elif isinstance(value, bool):
            flat[key] = int(value)
        else:
            flat[key] = value
    columns = {c.name for c in FAMILY_BY_EVENT_TYPE[event_type].columns}
    return {k: v for k, v in flat.items() if k in columns}


def _oid(prefix: str, value: str) -> str:
    return f"{prefix}:{value}"


def _ref_links(event_type: str, refs: list[dict[str, str]], payload: dict[str, Any]) -> list[ObjectLink]:
    links = []
    for ref in refs:
        kind = _REF_TYPES[ref["object_type"]]
        object_id = _oid(ref["object_type"], ref["object_id"])
        if kind == "Lesson" and event_type == "lesson.decided":
            links.append(ObjectLink(kind, object_id, "decides", {"kind": payload["kind"]},
                                    {"status": payload["decision"]}))
        elif kind == "Goal" and event_type == "goal.decided":
            links.append(ObjectLink(kind, object_id, "decides", {},
                                    {"status": payload["decision"], "step_count": payload["step_count"]}))
        else:
            links.append(ObjectLink(kind, object_id, _REF_QUALIFIERS.get(kind, "about")))
    return links


def _payload_links(event_type: str, p: dict[str, Any]) -> list[ObjectLink]:
    links = []
    if profile := p.get("profile"):
        links.append(ObjectLink("Profile", _oid("profile", profile), "uses profile", {"family": profile.split(".")[0]}))
    if model := p.get("model"):
        links.append(ObjectLink("Model", _oid("model", model), "served by", {"provider": p.get("provider")}))
    if prompt := p.get("prompt_version"):
        family = prompt.split("-v")[0]
        links.append(ObjectLink("Prompt Version", _oid("prompt", prompt), "with prompt", {"family": family}))
    if event_type == "deployment.recorded":
        links += _deployment_links(p)
    elif bundle := p.get("bundle_version"):
        links.append(ObjectLink("Bundle", _oid("bundle", bundle), "under bundle"))
    if tool := p.get("tool"):
        links.append(ObjectLink("Tool", _oid("tool", tool), "proposes"))
    if suite := p.get("suite"):
        links.append(ObjectLink("Eval Suite", _oid("suite", suite), "evaluates", {},
                                {"score_bp": p["score_bp"], "passed": int(p["passed"])}))
        links.append(ObjectLink("Dataset", _oid("dataset", p["dataset_version"]), "on dataset"))
    if event_type == "approval.decided":
        links.append(ObjectLink("Proposal", _oid("proposal", p["proposal_id"]), "decides",
                                {"approval_class": p["approval_class"]},
                                {"status": p["decision"], "version": p["proposal_version"]}))
    return links


def _deployment_links(p: dict[str, Any]) -> list[ObjectLink]:
    promote = p["action"] == "promote"
    links = [
        ObjectLink("Deployment", _oid("deployment", p["deployment_id"]), "records",
                   {"action": p["action"], "trigger": p["trigger"]}),
        ObjectLink("Bundle", _oid("bundle", p["bundle_version"]), "deploys", {},
                   {"status": "active"}),
    ]
    if previous := p.get("previous_bundle_version"):
        links.append(ObjectLink("Bundle", _oid("bundle", previous), "replaces", {},
                                {"status": "superseded" if promote else "rolled_back"}))
    if proposal := p.get("proposal_id"):
        links.append(ObjectLink("Proposal", _oid("proposal", proposal), "implements", {},
                                {"status": "promoted" if promote else "rolled_back"}))
    return links


def _relations(event_type: str, links: list[ObjectLink], p: dict[str, Any]) -> list[tuple[str, str, str]]:
    by_type: dict[str, list[str]] = {}
    for link in links:
        by_type.setdefault(link.object_type, []).append(link.object_id)
    relations = []
    for child, parent in (("Turn", "Session"), ("Turn", "Conversation"), ("Conversation", "Session")):
        relations += [(c, s, "part of") for c in by_type.get(child, []) for s in by_type.get(parent, [])]
    if event_type == "deployment.recorded":
        deployment = _oid("deployment", p["deployment_id"])
        if proposal := p.get("proposal_id"):
            relations.append((deployment, _oid("proposal", proposal), "implements"))
        if previous := p.get("previous_bundle_version"):
            qualifier = "replaces" if p["action"] == "promote" else "restored over"
            relations.append((_oid("bundle", p["bundle_version"]), _oid("bundle", previous), qualifier))
    return relations


def project(event: Any) -> Projection:
    """`event` is a validated SupervisorEvent (any variant)."""
    payload = event.payload.model_dump(mode="json", exclude_none=True)
    refs = [r.model_dump(mode="json") for r in event.objects]
    links = _ref_links(event.event_type, refs, payload) + _payload_links(event.event_type, payload)
    unique = list({(link.object_id, link.qualifier): link for link in links}.values())
    return Projection(
        event_id=event.event_id,
        activity=activity_for(event.event_type, payload),
        time=ocel_time(event.occurred_at),
        attributes=flatten(event.event_type, payload),
        objects=tuple(unique),
        relations=tuple(dict.fromkeys(_relations(event.event_type, unique, payload))),
    )


def write(connection: Connection, projection: Projection) -> None:
    """Insert the projection's rows; objects and links already present are left as they are."""
    t = TABLES
    connection.execute(insert(t["ocel_event"]).values(ocel_id=projection.event_id,
                                                      ocel_type=projection.activity.name))
    connection.execute(insert(t[f"ocel_event_{projection.activity.map}"]).values(
        ocel_id=projection.event_id, ocel_time=projection.time, **projection.attributes))
    for link in projection.objects:
        _ensure_object(connection, link)
        _record_changes(connection, link, projection.time)
        connection.execute(insert(t["ocel_event_object"]).prefix_with("OR IGNORE").values(
            ocel_event_id=projection.event_id, ocel_object_id=link.object_id, ocel_qualifier=link.qualifier))
    for source, target, qualifier in projection.relations:
        connection.execute(insert(t["ocel_object_object"]).prefix_with("OR IGNORE").values(
            ocel_source_id=source, ocel_target_id=target, ocel_qualifier=qualifier))


def _ensure_object(connection: Connection, link: ObjectLink) -> None:
    objects = TABLES["ocel_object"]
    if connection.execute(select(objects.c.ocel_id).where(objects.c.ocel_id == link.object_id)).first():
        return
    connection.execute(insert(objects).values(ocel_id=link.object_id, ocel_type=link.object_type))
    table = TABLES[f"ocel_object_{_OBJECT_MAP[link.object_type].map}"]
    initial = {k: v for k, v in link.initial.items() if k in table.c and v is not None}
    connection.execute(insert(table).values(ocel_id=link.object_id, ocel_time=EPOCH, **initial))


def _record_changes(connection: Connection, link: ObjectLink, time: str) -> None:
    table = TABLES[f"ocel_object_{_OBJECT_MAP[link.object_type].map}"]
    for name, value in link.changes.items():
        if name in table.c:
            connection.execute(insert(table).values(ocel_id=link.object_id, ocel_time=time,
                                                    ocel_changed_field=name, **{name: value}))
