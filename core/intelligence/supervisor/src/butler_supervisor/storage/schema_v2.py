"""Frozen schema v2 of the sovereign store: schema v1 plus governed memory (migration 0002). Never edit after release.

Adds:
- `supervisor_memory.lifecycle`: each revision's lifecycle (NULL on rows written before v2 = the type's default).
- `memory_links`: typed relations between memory, findings, reflections, evidence and proposals. Append-only;
  removed only by governed retention. Allowed (relation, source, target) pairs live in `memory_link_pairs` and
  are enforced by a trigger.
- `loop_runs`: every fast, session and phase loop run or skip, with its reason and next due time. Permanent.

Values below are literal copies, not imports, so later domain changes can never alter this frozen schema.
"""

from __future__ import annotations

from sqlalchemy import CheckConstraint, Column, Index, Integer, MetaData, PrimaryKeyConstraint, Table, Text

from butler_supervisor.storage import schema_v1

REVISION = "0002"
LIFECYCLES = ("open", "investigating", "supported", "refuted", "promoted", "rejected", "active", "superseded",
              "retired", "expired")
LOOPS = ("fast", "session", "phase")
LOOP_STATUSES = ("completed", "skipped", "failed")
_SUPPORT = ("evidence", "finding", "reflection")
LINK_PAIRS: tuple[tuple[str, str, str], ...] = (
    *(("evidence_for", s, "memory") for s in _SUPPORT),
    *(("evidence_against", s, "memory") for s in _SUPPORT),
    ("derived_from", "memory", "finding"),
    ("derived_from", "memory", "reflection"),
    *((r, "memory", "memory") for r in ("supersedes", "promoted_to", "duplicates", "contradicts")),
    ("proposes", "proposal", "memory"),
)
PERMANENT = ("loop_runs", "memory_link_pairs")
PURGEABLE = ("memory_links",)


def _in(column: str, values: tuple[str, ...]) -> str:
    return f"{column} IN ({', '.join(repr(v) for v in values)})"


LIFECYCLE_CHECK = f"lifecycle IS NULL OR {_in('lifecycle', LIFECYCLES)}"


def add_tables(md: MetaData) -> None:
    Table("memory_link_pairs", md,
          Column("relation", Text, nullable=False), Column("source_type", Text, nullable=False),
          Column("target_type", Text, nullable=False),
          PrimaryKeyConstraint("relation", "source_type", "target_type"))
    Table("memory_links", md,
          Column("link_id", Text, primary_key=True),
          Column("workspace_id", Text, nullable=False),
          Column("relation", Text, nullable=False),
          Column("source_type", Text, nullable=False), Column("source_id", Text, nullable=False),
          Column("target_type", Text, nullable=False), Column("target_id", Text, nullable=False),
          Column("created_at_us", Integer, nullable=False),
          Column("loop_run_id", Text),
          Index(None, "source_type", "source_id"), Index(None, "target_type", "target_id"))
    Table("loop_runs", md,
          Column("run_id", Text, primary_key=True),
          Column("workspace_id", Text, nullable=False),
          Column("loop", Text, CheckConstraint(_in("loop", LOOPS), name="loop"), nullable=False),
          Column("status", Text, CheckConstraint(_in("status", LOOP_STATUSES), name="status"), nullable=False),
          Column("reason", Text, nullable=False),
          Column("started_at_us", Integer, nullable=False),
          Column("finished_at_us", Integer, nullable=False),
          Column("counts_json", Text, nullable=False),
          Column("next_due_us", Integer),
          Index(None, "loop", "status", "started_at_us"))


def metadata() -> MetaData:
    md = schema_v1.metadata()
    md.tables["supervisor_memory"].append_column(
        Column("lifecycle", Text, CheckConstraint(LIFECYCLE_CHECK, name="lifecycle")))
    add_tables(md)
    return md


def add_lifecycle_column() -> str:
    return ("ALTER TABLE supervisor_memory ADD COLUMN lifecycle TEXT "
            f"CONSTRAINT ck_supervisor_memory_lifecycle CHECK ({LIFECYCLE_CHECK})")


def ddl_after_tables() -> list[str]:
    statements = []
    for table in PERMANENT + PURGEABLE:
        statements.append(f"CREATE TRIGGER {table}_no_update BEFORE UPDATE ON {table} "
                          f"BEGIN SELECT RAISE(ABORT, '{table} is append-only'); END")
    for table in PERMANENT:
        statements.append(f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
                          f"BEGIN SELECT RAISE(ABORT, '{table} is permanent'); END")
    for table in PURGEABLE:
        statements.append(f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
                          f"WHEN (SELECT active FROM maintenance WHERE id = 1) IS NOT 1 "
                          f"BEGIN SELECT RAISE(ABORT, '{table} rows are removed only by governed retention'); END")
    statements.append(
        "CREATE TRIGGER memory_links_pair BEFORE INSERT ON memory_links WHEN NOT EXISTS ("
        "SELECT 1 FROM memory_link_pairs p WHERE p.relation = new.relation AND p.source_type = new.source_type "
        "AND p.target_type = new.target_type) "
        "BEGIN SELECT RAISE(ABORT, 'cannot link these record types with this relation'); END")
    return statements


def seed_rows() -> dict[str, list[dict[str, object]]]:
    return {"memory_link_pairs": [{"relation": r, "source_type": s, "target_type": t} for r, s, t in LINK_PAIRS]}
