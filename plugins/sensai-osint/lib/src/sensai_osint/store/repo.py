"""Repository over the PostgreSQL case store. All person data goes through the Sealer; entity keys are keyed."""

from __future__ import annotations

import hashlib
import uuid
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from importlib import resources
from typing import Any

import psycopg

from sensai_osint.cases import Case, CaseSpec, CaseStatus
from sensai_osint.models import PERSON_TYPES, EntityRef, EntityType, Finding, now
from sensai_osint.store.crypto import Sealer

Clock = Callable[[], datetime]


def connect(conninfo: str) -> psycopg.Connection:
    connection = psycopg.connect(conninfo, autocommit=False)
    migrate(connection)
    return connection


def migrate(connection: psycopg.Connection) -> None:
    sql = resources.files("sensai_osint.store").joinpath("schema.sql").read_text(encoding="utf-8")
    with connection.transaction():
        connection.execute(sql)


@dataclass(frozen=True)
class StoredEntity:
    key: str
    ref: EntityRef
    depth: int
    is_subject: bool


def _entry_hash(prev: str | None, at: datetime, actor: str, action: str, case_id: str | None, detail: str) -> str:
    """Canonical UTC time, so the chain verifies whatever timezone the database session reports."""
    stamp = at.astimezone(UTC).isoformat(timespec="microseconds")
    return hashlib.sha256(f"{prev}|{stamp}|{actor}|{action}|{case_id}|{detail}".encode()).hexdigest()


class Store:
    def __init__(self, connection: psycopg.Connection, sealer: Sealer, clock: Clock = now) -> None:
        self.db = connection
        self.sealer = sealer
        self.clock = clock

    # --- keys ----------------------------------------------------------------------------------------------

    def entity_key(self, case_id: str, ref: EntityRef) -> str:
        return self.sealer.lookup(f"{case_id}|{ref.type.value}|{ref.value}")[:40]

    # --- cases -----------------------------------------------------------------------------------------------

    def create_case(self, case: Case) -> None:
        spec = case.spec
        with self.db.transaction():
            self.db.execute(
                "INSERT INTO cases (case_id, title, subject_kind, basis, spec_sealed, max_depth, step_budget, status,"
                " authentication, opened_at) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)",
                (case.case_id, spec.title, spec.subject_kind.value, spec.basis.value,
                 self.sealer.seal(spec.model_dump(mode="json"), f"case:{case.case_id}"), spec.max_depth,
                 spec.step_budget, case.status.value, case.authentication, case.opened_at))
            for subject in spec.subjects:
                self._upsert_entity(case.case_id, subject, depth=0, is_subject=True)
            self.audit("person", "case.opened", case.case_id,
                       f"{spec.subject_kind.value} case, basis {spec.basis.value}, {len(spec.subjects)} subjects")

    def case(self, case_id: str) -> Case:
        row = self.db.execute("SELECT spec_sealed, status, opened_at, authentication FROM cases WHERE case_id = %s",
                              (case_id,)).fetchone()
        if row is None:
            raise KeyError(f"no case {case_id}")
        spec = CaseSpec.model_validate(self.sealer.open(row[0], f"case:{case_id}"))
        return Case(case_id=case_id, spec=spec, status=CaseStatus(row[1]), opened_at=row[2], authentication=row[3])

    def cases(self) -> list[dict[str, Any]]:
        rows = self.db.execute("SELECT case_id, title, subject_kind, basis, status, opened_at FROM cases"
                               " ORDER BY opened_at DESC").fetchall()
        return [dict(zip(("case_id", "title", "subject_kind", "basis", "status", "opened_at"), r, strict=True))
                for r in rows]

    def close_case(self, case_id: str) -> None:
        with self.db.transaction():
            self.db.execute("UPDATE cases SET status = 'closed', closed_at = %s WHERE case_id = %s",
                            (self.clock(), case_id))
            self.audit("person", "case.closed", case_id, "closed")

    def delete_case(self, case_id: str, authentication: str) -> None:
        with self.db.transaction():
            deleted = self.db.execute("DELETE FROM cases WHERE case_id = %s", (case_id,)).rowcount
            if not deleted:
                raise KeyError(f"no case {case_id}")
            self.audit("person", "case.deleted", case_id, f"all case data deleted ({authentication})")

    # --- entities --------------------------------------------------------------------------------------------

    def _upsert_entity(self, case_id: str, ref: EntityRef, depth: int, is_subject: bool = False) -> tuple[str, bool]:
        key = self.entity_key(case_id, ref)
        person = ref.type in PERSON_TYPES
        row = self.db.execute(
            "INSERT INTO entities (entity_key, case_id, type, value_plain, value_sealed, value_lookup, depth,"
            " is_subject, first_seen) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)"
            " ON CONFLICT (entity_key) DO UPDATE SET depth = LEAST(entities.depth, EXCLUDED.depth),"
            " is_subject = entities.is_subject OR EXCLUDED.is_subject RETURNING (xmax = 0)",
            (key, case_id, ref.type.value, None if person else ref.value,
             self.sealer.seal(ref.value, f"entity:{key}") if person else None,
             self.sealer.lookup(f"{ref.type.value}|{ref.value}"), depth, is_subject, self.clock())).fetchone()
        return key, bool(row and row[0])

    def upsert_entity(self, case_id: str, ref: EntityRef, depth: int) -> tuple[str, bool]:
        return self._upsert_entity(case_id, ref, depth)

    def _ref(self, key: str, kind: str, plain: str | None, sealed: bytes | None) -> EntityRef:
        value = plain if plain is not None else self.sealer.open(sealed, f"entity:{key}")
        return EntityRef(type=EntityType(kind), value=value)

    def entity(self, key: str) -> StoredEntity:
        row = self.db.execute("SELECT type, value_plain, value_sealed, depth, is_subject FROM entities"
                              " WHERE entity_key = %s", (key,)).fetchone()
        if row is None:
            raise KeyError(f"no entity {key}")
        return StoredEntity(key, self._ref(key, row[0], row[1], row[2]), row[3], row[4])

    def entities(self, case_id: str) -> list[StoredEntity]:
        rows = self.db.execute("SELECT entity_key, type, value_plain, value_sealed, depth, is_subject FROM entities"
                               " WHERE case_id = %s ORDER BY depth, first_seen, entity_key", (case_id,)).fetchall()
        return [StoredEntity(r[0], self._ref(r[0], r[1], r[2], r[3]), r[4], r[5]) for r in rows]

    def find_entity(self, case_id: str, ref: EntityRef) -> StoredEntity | None:
        key = self.entity_key(case_id, ref)
        try:
            return self.entity(key)
        except KeyError:
            return None

    # --- runs, observations, edges ---------------------------------------------------------------------------

    def attempted(self, case_id: str) -> set[tuple[str, str]]:
        """(tool, entity) pairs already run, denied, missing, failed or awaiting a decision."""
        rows = self.db.execute(
            "SELECT tool, entity_key FROM runs WHERE case_id = %s AND outcome <> 'paused'"
            " UNION SELECT tool, entity_key FROM pauses WHERE case_id = %s AND status IN ('pending', 'denied')",
            (case_id, case_id)).fetchall()
        return {(r[0], r[1]) for r in rows}

    def run_count(self, case_id: str) -> int:
        return self.db.execute("SELECT count(*) FROM runs WHERE case_id = %s AND outcome IN ('ran', 'failed')",
                               (case_id,)).fetchone()[0]

    def record_run(self, case_id: str, tool: str, entity_key: str, *, activity: str, outcome: str,
                   tool_version: str | None = None, duration_ms: int | None = None, argv: list[str] | None = None,
                   raw: str | None = None, note: str | None = None) -> str:
        run_id = f"run-{uuid.uuid4().hex[:16]}"
        self.db.execute(
            "INSERT INTO runs (run_id, case_id, tool, tool_version, entity_key, activity, outcome, started_at,"
            " duration_ms, argv_hash, raw_sealed, note) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)",
            (run_id, case_id, tool, tool_version, entity_key, activity, outcome, self.clock(), duration_ms,
             hashlib.sha256("\x00".join(argv).encode()).hexdigest() if argv else None,
             self.sealer.seal(raw[:1_000_000], f"run:{run_id}") if raw else None, note))
        return run_id

    def finish_run(self, run_id: str, findings: int, new_entities: int, dropped: int, quarantined: int) -> None:
        self.db.execute("UPDATE runs SET findings = %s, new_entities = %s, dropped = %s, quarantined = %s"
                        " WHERE run_id = %s", (findings, new_entities, dropped, quarantined, run_id))

    def add_observation(self, case_id: str, entity_key: str, run_id: str, finding: Finding) -> None:
        self.db.execute(
            "INSERT INTO observations (case_id, entity_key, run_id, attributes_sealed, categories, confidence,"
            " observed_at) VALUES (%s, %s, %s, %s, %s, %s, %s)",
            (case_id, entity_key, run_id, self.sealer.seal(finding.attributes, f"observation:{entity_key}"),
             sorted(c.value for c in finding.categories), finding.confidence, self.clock()))

    def observations(self, entity_key: str) -> list[dict[str, Any]]:
        rows = self.db.execute("SELECT o.attributes_sealed, o.categories, o.confidence, r.tool FROM observations o"
                               " JOIN runs r USING (run_id) WHERE o.entity_key = %s ORDER BY o.observation_id",
                               (entity_key,)).fetchall()
        return [{"tool": r[3], "confidence": r[2], "categories": r[1],
                 "attributes": self.sealer.open(r[0], f"observation:{entity_key}")} for r in rows]

    def add_edge(self, case_id: str, source: str, target: str, relation: str, run_id: str, confidence: float) -> None:
        self.db.execute("INSERT INTO edges (case_id, source_key, target_key, relation, run_id, confidence)"
                        " VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT DO NOTHING",
                        (case_id, source, target, relation, run_id, confidence))

    def edges(self, case_id: str) -> list[tuple[str, str, str, float]]:
        return [tuple(r) for r in self.db.execute(
            "SELECT source_key, target_key, relation, confidence FROM edges WHERE case_id = %s"
            " ORDER BY relation, source_key, target_key", (case_id,)).fetchall()]

    def runs(self, case_id: str) -> list[dict[str, Any]]:
        rows = self.db.execute("SELECT tool, tool_version, outcome, findings, new_entities, dropped, quarantined,"
                               " note FROM runs WHERE case_id = %s ORDER BY started_at, run_id", (case_id,)).fetchall()
        keys = ("tool", "tool_version", "outcome", "findings", "new_entities", "dropped", "quarantined", "note")
        return [dict(zip(keys, r, strict=True)) for r in rows]

    # --- pauses and quarantine -------------------------------------------------------------------------------

    def pending_pause(self, case_id: str, tool: str, entity_key: str) -> str | None:
        row = self.db.execute("SELECT pause_id FROM pauses WHERE case_id = %s AND tool = %s AND entity_key = %s"
                              " AND status = 'pending'", (case_id, tool, entity_key)).fetchone()
        return row[0] if row else None

    def add_pause(self, case_id: str, tool: str, entity_key: str, triggers: tuple[str, ...],
                  reasons: tuple[str, ...]) -> str:
        pause_id = f"pause-{uuid.uuid4().hex[:12]}"
        self.db.execute("INSERT INTO pauses (pause_id, case_id, tool, entity_key, triggers, reasons_sealed, status,"
                        " created_at) VALUES (%s, %s, %s, %s, %s, %s, 'pending', %s)",
                        (pause_id, case_id, tool, entity_key, list(triggers),
                         self.sealer.seal(list(reasons), f"pause:{pause_id}"), self.clock()))
        return pause_id

    def pauses(self, case_id: str, status: str = "pending") -> list[dict[str, Any]]:
        rows = self.db.execute("SELECT pause_id, tool, entity_key, triggers, reasons_sealed FROM pauses"
                               " WHERE case_id = %s AND status = %s ORDER BY created_at", (case_id, status)).fetchall()
        return [{"pause_id": r[0], "tool": r[1], "entity": self.entity(r[2]).ref.model_dump(mode="json"),
                 "triggers": r[3], "reasons": self.sealer.open(r[4], f"pause:{r[0]}")} for r in rows]

    def pause(self, pause_id: str) -> dict[str, Any]:
        row = self.db.execute("SELECT case_id, tool, entity_key, triggers, status FROM pauses WHERE pause_id = %s",
                              (pause_id,)).fetchone()
        if row is None:
            raise KeyError(f"no pause {pause_id}")
        return dict(zip(("case_id", "tool", "entity_key", "triggers", "status"), row, strict=True))

    def decide_pause(self, pause_id: str, allow: bool, reason: str, authentication: str) -> None:
        with self.db.transaction():
            info = self.pause(pause_id)
            self.db.execute("UPDATE pauses SET status = %s, decided_at = %s, decision_sealed = %s, authentication = %s"
                            " WHERE pause_id = %s AND status = 'pending'",
                            ("allowed" if allow else "denied", self.clock(),
                             self.sealer.seal({"reason": reason}, f"decision:{pause_id}"), authentication, pause_id))
            self.audit("person", "pause.allowed" if allow else "pause.denied", info["case_id"],
                       f"{info['tool']} {','.join(info['triggers'])[:200]} ({authentication})")

    def approved_triggers(self, case_id: str, tool: str, entity_key: str) -> frozenset[str]:
        rows = self.db.execute("SELECT triggers FROM pauses WHERE case_id = %s AND tool = %s AND entity_key = %s"
                               " AND status = 'allowed'", (case_id, tool, entity_key)).fetchall()
        return frozenset(t for r in rows for t in r[0])

    def quarantine(self, case_id: str, run_id: str, finding: Finding, reason: str) -> str:
        qid = f"q-{uuid.uuid4().hex[:12]}"
        self.db.execute("INSERT INTO quarantine (quarantine_id, case_id, run_id, finding_sealed, reason, status)"
                        " VALUES (%s, %s, %s, %s, %s, 'pending')",
                        (qid, case_id, run_id, self.sealer.seal(finding.model_dump(mode="json"), f"quarantine:{qid}"),
                         reason))
        return qid

    def quarantined(self, case_id: str) -> list[dict[str, Any]]:
        rows = self.db.execute("SELECT quarantine_id, run_id, finding_sealed, reason FROM quarantine WHERE case_id = %s"
                               " AND status = 'pending'", (case_id,)).fetchall()
        return [{"quarantine_id": r[0], "run_id": r[1], "reason": r[3],
                 "finding": self.sealer.open(r[2], f"quarantine:{r[0]}")} for r in rows]

    def resolve_quarantine(self, qid: str, keep: bool) -> tuple[str, str, Finding] | None:
        row = self.db.execute("SELECT case_id, run_id, finding_sealed FROM quarantine WHERE quarantine_id = %s"
                              " AND status = 'pending'", (qid,)).fetchone()
        if row is None:
            raise KeyError(f"no pending quarantine item {qid}")
        self.db.execute("UPDATE quarantine SET status = %s, decided_at = %s WHERE quarantine_id = %s",
                        ("kept" if keep else "discarded", self.clock(), qid))
        if not keep:
            return None
        return row[0], row[1], Finding.model_validate(self.sealer.open(row[2], f"quarantine:{qid}"))

    # --- tools and audit -------------------------------------------------------------------------------------

    def record_tool(self, name: str, version: str | None, path: str | None, installed_by: str) -> None:
        self.db.execute("INSERT INTO tools (name, version, path, installed_by, recorded_at) VALUES (%s, %s, %s, %s, %s)"
                        " ON CONFLICT (name) DO UPDATE SET version = EXCLUDED.version, path = EXCLUDED.path,"
                        " installed_by = EXCLUDED.installed_by, recorded_at = EXCLUDED.recorded_at",
                        (name, version, path, installed_by, self.clock()))

    def audit(self, actor: str, action: str, case_id: str | None, detail: str) -> None:
        prev = self.db.execute("SELECT entry_hash FROM audit ORDER BY seq DESC LIMIT 1").fetchone()
        at = self.clock()
        prev_hash = prev[0] if prev else None
        entry = _entry_hash(prev_hash, at, actor, action, case_id, detail[:500])
        self.db.execute("INSERT INTO audit (at, actor, action, case_id, detail, prev_hash, entry_hash)"
                        " VALUES (%s, %s, %s, %s, %s, %s, %s)", (at, actor, action, case_id, detail[:500], prev_hash,
                                                                 entry))

    def verify_audit(self) -> tuple[bool, int]:
        previous = None
        rows = self.db.execute("SELECT at, actor, action, case_id, detail, prev_hash, entry_hash FROM audit"
                               " ORDER BY seq").fetchall()
        for at, actor, action, case_id, detail, prev_hash, entry in rows:
            if prev_hash != previous or _entry_hash(previous, at, actor, action, case_id, detail) != entry:
                return False, len(rows)
            previous = entry
        return True, len(rows)

    def commit(self) -> None:
        self.db.commit()
