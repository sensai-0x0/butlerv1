"""Frozen schema v1 of the sovereign store. Never edit after release: migration 0001 creates exactly this.

Design:
- Times are INTEGER microseconds since the Unix epoch (UTC) in `*_us` columns; OCEL tables use ISO 8601 text
  `ocel_time` as the standard expects.
- Append-only tables reject UPDATE always and DELETE unless the governed retention job holds the maintenance
  flag (it writes an audit entry for every purge). The audit table rejects both, forever.
- Versioned records are immutable revisions: (id, revision) keys, a new row per change, never an UPDATE.
- Content-bearing record bodies are sealed (AES-GCM) in `record_sealed`; indexed columns are shape-only.
- OCEL 2.0 tables are named `ocel_<spec name>`; `processlog.export` writes them with the bare spec names.
"""

from __future__ import annotations

from sqlalchemy import (
    CheckConstraint,
    Column,
    Float,
    ForeignKey,
    Index,
    Integer,
    LargeBinary,
    MetaData,
    PrimaryKeyConstraint,
    Table,
    Text,
    UniqueConstraint,
)

from butler_supervisor.processlog import catalog_v1 as catalog

REVISION = "0001"
NAMING = {"ix": "ix_%(table_name)s_%(column_0_N_name)s", "uq": "uq_%(table_name)s_%(column_0_N_name)s",
          "ck": "ck_%(table_name)s_%(constraint_name)s", "fk": "fk_%(table_name)s_%(column_0_name)s",
          "pk": "pk_%(table_name)s"}


def _hash(name: str, nullable: bool = False) -> Column:
    return Column(name, Text, CheckConstraint(f"length({name}) = 64", name=f"{name}_len"), nullable=nullable)


def _sovereign(md: MetaData) -> None:
    Table("store_meta", md, Column("key", Text, primary_key=True), Column("value", Text, nullable=False))
    Table("maintenance", md, Column("id", Integer, CheckConstraint("id = 1", name="singleton"), primary_key=True),
          Column("active", Integer, CheckConstraint("active IN (0, 1)", name="flag"), nullable=False))

    Table("supervisor_events", md,
          Column("seq", Integer, primary_key=True, autoincrement=True),
          Column("event_id", Text, nullable=False, unique=True),
          Column("event_type", Text, nullable=False),
          Column("activity", Text, nullable=False),
          Column("schema_version", Text, nullable=False),
          Column("occurred_at_us", Integer, nullable=False),
          Column("recorded_at_us", Integer, nullable=False),
          Column("ingested_at_us", Integer, nullable=False),
          Column("actor_type", Text, nullable=False),
          Column("actor_id", Text, nullable=False),
          Column("subject_type", Text), Column("subject_id", Text),
          Column("domain", Text, nullable=False),
          Column("workspace_id", Text, nullable=False),
          Column("correlation_id", Text, nullable=False),
          Column("causation_id", Text),
          Column("source_version", Text),
          Column("sensitivity", Text, nullable=False),
          _hash("payload_hash"),
          Column("payload_sealed", LargeBinary, nullable=False),
          Column("objects_json", Text, nullable=False),
          Index(None, "workspace_id", "occurred_at_us"), Index(None, "event_type", "occurred_at_us"),
          Index(None, "correlation_id"))
    Table("dead_letters", md,
          Column("id", Integer, primary_key=True, autoincrement=True),
          Column("received_at_us", Integer, nullable=False),
          Column("reason_code", Text, nullable=False),
          _hash("raw_hash"),
          Column("raw_sealed", LargeBinary, nullable=False),
          UniqueConstraint("raw_hash"))
    Table("evidence_records", md,
          Column("evidence_id", Text, primary_key=True),
          Column("workspace_id", Text, nullable=False),
          Column("source_type", Text, nullable=False),
          Column("source_id", Text, nullable=False),
          Column("source_version", Text),
          Column("content_hash", Text),
          Column("locator", Text),
          Column("observed_at_us", Integer, nullable=False),
          Column("sensitivity", Text, nullable=False),
          Index(None, "source_type", "source_id"))

    def versioned(name: str, key: str, *columns: Column) -> Table:
        return Table(name, md,
                     Column(key, Text, nullable=False),
                     Column("revision", Integer, CheckConstraint("revision >= 1", name="revision"), nullable=False),
                     Column("workspace_id", Text, nullable=False),
                     Column("created_at_us", Integer, nullable=False),
                     *columns,
                     _hash("record_hash"),
                     Column("record_sealed", LargeBinary, nullable=False),
                     PrimaryKeyConstraint(key, "revision"))

    versioned("reflections", "reflection_id",
              Column("scope", Text, nullable=False), Column("scope_id", Text, nullable=False),
              Column("status", Text, nullable=False), Column("generator_version", Text, nullable=False),
              Index(None, "scope", "scope_id"))
    versioned("findings", "finding_id",
              Column("category", Text, nullable=False), Column("status", Text, nullable=False),
              Column("epistemic_status", Text, nullable=False), _hash("signature"),
              Column("confidence", Float, nullable=False),
              Column("first_observed_at_us", Integer, nullable=False),
              Column("last_observed_at_us", Integer, nullable=False),
              Index(None, "signature"), Index(None, "status"))
    versioned("improvement_proposals", "proposal_id",
              Column("version", Integer, nullable=False), Column("proposal_type", Text, nullable=False),
              Column("approval_class", Text, nullable=False), Column("status", Text, nullable=False),
              _hash("proposed_diff_hash"), _hash("candidate_bundle_version", nullable=True),
              Index(None, "status"))
    versioned("supervisor_memory", "memory_id",
              Column("memory_type", Text, nullable=False), Column("epistemic_status", Text, nullable=False),
              Column("title", Text, nullable=False), Column("summary", Text, nullable=False),
              Column("confidence", Float, nullable=False), Column("expires_at_us", Integer),
              Column("source_record_type", Text, nullable=False), Column("source_record_id", Text, nullable=False),
              Index(None, "memory_type", "epistemic_status"))

    for link, key in (("finding_evidence", "finding_id"), ("proposal_evidence", "proposal_id")):
        Table(link, md,
              Column(key, Text, nullable=False), Column("revision", Integer, nullable=False),
              Column("evidence_id", Text, ForeignKey("evidence_records.evidence_id"), nullable=False),
              PrimaryKeyConstraint(key, "revision", "evidence_id"))

    Table("experiment_runs", md,
          Column("experiment_id", Text, primary_key=True),
          Column("workspace_id", Text, nullable=False),
          Column("proposal_id", Text, nullable=False), Column("proposal_version", Integer, nullable=False),
          _hash("diff_hash"), Column("result", Text, nullable=False),
          Column("started_at_us", Integer, nullable=False), Column("completed_at_us", Integer),
          _hash("record_hash"), Column("record_sealed", LargeBinary, nullable=False),
          Index(None, "proposal_id", "proposal_version"))
    Table("experiment_metrics", md,
          Column("experiment_id", Text, ForeignKey("experiment_runs.experiment_id"), nullable=False),
          Column("arm", Text, CheckConstraint("arm IN ('baseline', 'candidate')", name="arm"), nullable=False),
          Column("metric", Text, nullable=False), Column("value", Float, nullable=False),
          PrimaryKeyConstraint("experiment_id", "arm", "metric"))
    Table("approval_decisions", md,
          Column("approval_id", Text, primary_key=True),
          Column("proposal_id", Text, nullable=False), Column("proposal_version", Integer, nullable=False),
          Column("approval_class", Text, nullable=False), _hash("diff_hash"),
          Column("decision", Text, nullable=False),
          Column("decided_at_us", Integer, nullable=False), Column("expires_at_us", Integer, nullable=False),
          _hash("signing_key_id"), Column("record_json", Text, nullable=False),
          Index(None, "proposal_id", "proposal_version"))
    Table("deployment_records", md,
          Column("deployment_id", Text, primary_key=True),
          Column("workspace_id", Text, nullable=False),
          Column("proposal_id", Text), Column("approval_id", Text, ForeignKey("approval_decisions.approval_id")),
          Column("action", Text, nullable=False), Column("trigger", Text, nullable=False),
          _hash("previous_version"), _hash("deployed_version"), _hash("rollback_target"),
          Column("deployed_at_us", Integer, nullable=False), Column("health_status", Text, nullable=False),
          Column("record_json", Text, nullable=False),
          Index(None, "deployed_at_us"))
    Table("bundle_versions", md,
          Column("bundle_version", Text, CheckConstraint("length(bundle_version) = 64", name="len"),
                 primary_key=True),
          Column("parent_version", Text), Column("origin", Text, nullable=False),
          Column("created_at_us", Integer, nullable=False), Column("canonical", LargeBinary, nullable=False))
    Table("dataset_manifests", md,
          Column("dataset_version", Text, primary_key=True), Column("name", Text, nullable=False),
          Column("created_at_us", Integer, nullable=False), Column("manifest_json", Text, nullable=False))
    Table("component_manifests", md,
          Column("component_id", Text, nullable=False), Column("version", Text, nullable=False),
          Column("kind", Text, nullable=False), _hash("content_hash"),
          Column("created_at_us", Integer, nullable=False), PrimaryKeyConstraint("component_id", "version"))
    Table("audit_events", md,
          Column("sequence", Integer, primary_key=True, autoincrement=False),
          Column("audit_id", Text, nullable=False, unique=True),
          Column("workspace_id", Text, nullable=False),
          Column("occurred_at", Text, nullable=False),
          Column("actor_id", Text, nullable=False), Column("actor_type", Text, nullable=False),
          Column("action", Text, nullable=False), Column("target_type", Text, nullable=False),
          Column("target_id", Text, nullable=False), Column("reason", Text, nullable=False),
          Column("correlation_id", Text, nullable=False), Column("outcome", Text, nullable=False),
          Column("before_hash", Text), Column("after_hash", Text), Column("prev_hash", Text),
          Column("entry_hash", Text, nullable=False, unique=True))
    Table("outbox_events", md,
          Column("id", Integer, primary_key=True, autoincrement=True),
          Column("created_at_us", Integer, nullable=False), Column("method", Text, nullable=False),
          Column("params_json", Text, nullable=False),
          Column("status", Text, CheckConstraint("status IN ('pending', 'sent', 'failed')", name="status"),
                 nullable=False),
          Column("attempts", Integer, nullable=False), Index(None, "status", "created_at_us"))


def _ocel(md: MetaData) -> None:
    Table("ocel_event_map_type", md, Column("ocel_type", Text, primary_key=True),
          Column("ocel_type_map", Text, nullable=False, unique=True))
    Table("ocel_object_map_type", md, Column("ocel_type", Text, primary_key=True),
          Column("ocel_type_map", Text, nullable=False, unique=True))
    Table("ocel_event", md, Column("ocel_id", Text, primary_key=True),
          Column("ocel_type", Text, ForeignKey("ocel_event_map_type.ocel_type"), nullable=False),
          Index(None, "ocel_type"))
    Table("ocel_object", md, Column("ocel_id", Text, primary_key=True),
          Column("ocel_type", Text, ForeignKey("ocel_object_map_type.ocel_type"), nullable=False),
          Index(None, "ocel_type"))
    Table("ocel_event_object", md,
          Column("ocel_event_id", Text, ForeignKey("ocel_event.ocel_id"), nullable=False),
          Column("ocel_object_id", Text, ForeignKey("ocel_object.ocel_id"), nullable=False),
          Column("ocel_qualifier", Text, nullable=False),
          PrimaryKeyConstraint("ocel_event_id", "ocel_object_id", "ocel_qualifier"),
          Index(None, "ocel_object_id"))
    Table("ocel_object_object", md,
          Column("ocel_source_id", Text, ForeignKey("ocel_object.ocel_id"), nullable=False),
          Column("ocel_target_id", Text, ForeignKey("ocel_object.ocel_id"), nullable=False),
          Column("ocel_qualifier", Text, nullable=False),
          PrimaryKeyConstraint("ocel_source_id", "ocel_target_id", "ocel_qualifier"))
    families = {a.map: f for f in catalog.EVENT_FAMILIES for a in f.activities}
    for activity in catalog.ACTIVITIES:
        Table(f"ocel_event_{activity.map}", md,
              Column("ocel_id", Text, ForeignKey("ocel_event.ocel_id"), primary_key=True),
              Column("ocel_time", Text, nullable=False),
              *[Column(c.name, Integer if c.sql_type == "INTEGER" else Text) for c in families[activity.map].columns],
              Index(None, "ocel_time"))
    for kind in catalog.OBJECT_TYPES:
        Table(f"ocel_object_{kind.map}", md,
              Column("ocel_id", Text, ForeignKey("ocel_object.ocel_id"), nullable=False),
              Column("ocel_time", Text, nullable=False),
              *[Column(c.name, Integer if c.sql_type == "INTEGER" else Text) for c in kind.attributes],
              Column("ocel_changed_field", Text),
              Index(None, "ocel_id", "ocel_time"))


def metadata() -> MetaData:
    md = MetaData(naming_convention=NAMING)
    _sovereign(md)
    _ocel(md)
    return md


APPEND_ONLY_PURGEABLE = ("supervisor_events", "dead_letters", "evidence_records", "reflections", "findings",
                         "improvement_proposals", "supervisor_memory", "finding_evidence", "proposal_evidence",
                         "experiment_runs", "experiment_metrics")
APPEND_ONLY_FOREVER = ("audit_events", "approval_decisions", "deployment_records", "bundle_versions",
                       "dataset_manifests", "component_manifests")


def _guards() -> list[str]:
    statements = []
    for table in APPEND_ONLY_PURGEABLE + APPEND_ONLY_FOREVER:
        statements.append(
            f"CREATE TRIGGER {table}_no_update BEFORE UPDATE ON {table} "
            f"BEGIN SELECT RAISE(ABORT, '{table} is append-only'); END")
    for table in APPEND_ONLY_PURGEABLE:
        statements.append(
            f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
            f"WHEN (SELECT active FROM maintenance WHERE id = 1) IS NOT 1 "
            f"BEGIN SELECT RAISE(ABORT, '{table} rows are removed only by governed retention'); END")
    for table in APPEND_ONLY_FOREVER:
        statements.append(
            f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
            f"BEGIN SELECT RAISE(ABORT, '{table} is permanent'); END")
    return statements


def _search() -> list[str]:
    """FTS5 over the Supervisor's own memory (title and summary only; never product content)."""
    return [
        "CREATE VIRTUAL TABLE supervisor_memory_fts USING fts5(title, summary, content='supervisor_memory', "
        "content_rowid='rowid', tokenize='porter unicode61')",
        "CREATE TRIGGER supervisor_memory_fts_insert AFTER INSERT ON supervisor_memory BEGIN "
        "INSERT INTO supervisor_memory_fts(rowid, title, summary) VALUES (new.rowid, new.title, new.summary); END",
        "CREATE TRIGGER supervisor_memory_fts_delete AFTER DELETE ON supervisor_memory BEGIN "
        "INSERT INTO supervisor_memory_fts(supervisor_memory_fts, rowid, title, summary) "
        "VALUES ('delete', old.rowid, old.title, old.summary); END",
    ]


def _views() -> list[str]:
    """Flat, case-notion-agnostic event log: filter by object_type to choose the case (Turn, Session, Proposal...)."""
    return [
        "CREATE VIEW pm_flat_log AS "
        "SELECT o.ocel_type AS object_type, eo.ocel_object_id AS case_id, e.ocel_type AS activity, "
        "se.occurred_at_us AS timestamp_us, se.seq AS seq, e.ocel_id AS event_id, se.actor_type AS resource, "
        "eo.ocel_qualifier AS qualifier "
        "FROM ocel_event_object eo JOIN ocel_event e ON e.ocel_id = eo.ocel_event_id "
        "JOIN ocel_object o ON o.ocel_id = eo.ocel_object_id "
        "JOIN supervisor_events se ON se.event_id = e.ocel_id",
        "CREATE VIEW pm_directly_follows AS "
        "SELECT object_type, activity AS source, next_activity AS target, COUNT(*) AS frequency, "
        "CAST(AVG(next_timestamp_us - timestamp_us) AS INTEGER) AS mean_wait_us FROM ("
        "SELECT object_type, case_id, activity, timestamp_us, "
        "LEAD(activity) OVER w AS next_activity, LEAD(timestamp_us) OVER w AS next_timestamp_us "
        "FROM pm_flat_log WINDOW w AS (PARTITION BY object_type, case_id ORDER BY timestamp_us, seq)) "
        "WHERE next_activity IS NOT NULL GROUP BY object_type, activity, next_activity",
    ]


def seed_rows() -> dict[str, list[dict[str, object]]]:
    return {
        "maintenance": [{"id": 1, "active": 0}],
        "ocel_event_map_type": [{"ocel_type": a.name, "ocel_type_map": a.map} for a in catalog.ACTIVITIES],
        "ocel_object_map_type": [{"ocel_type": o.name, "ocel_type_map": o.map} for o in catalog.OBJECT_TYPES],
    }


def ddl_after_tables() -> list[str]:
    return _guards() + _search() + _views()
