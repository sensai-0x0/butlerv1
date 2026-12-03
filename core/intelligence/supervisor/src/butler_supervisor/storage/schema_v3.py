"""Frozen schema v3 of the sovereign store: schema v2 plus amendment overlays (migration 0003). Never edit after
release.

Adds:
- `memory_amendments`: revisioned, sealed amendment records (the mem_agent's edits). The original memory revision
  is never touched. `title` and `summary` are kept in clear, like `supervisor_memory`'s, so they can be searched.
  Append-only; removed only by governed retention.
- `memory_amendment_fts`: FTS5 over amendment text, so search matches what agents actually read.
- An `amends` link pair: amendment → memory.

Values are literal copies, not imports, so later domain changes can never alter this frozen schema.
"""

from __future__ import annotations

from sqlalchemy import (
    CheckConstraint,
    Column,
    Float,
    Index,
    Integer,
    LargeBinary,
    MetaData,
    PrimaryKeyConstraint,
    Table,
    Text,
)

from butler_supervisor.storage import schema_v2

REVISION = "0003"
STATUSES = ("proposed", "applied", "withdrawn", "rejected")
LINK_PAIRS: tuple[tuple[str, str, str], ...] = (("amends", "amendment", "memory"),)
PURGEABLE = ("memory_amendments",)


def add_tables(md: MetaData) -> None:
    Table("memory_amendments", md,
          Column("amendment_id", Text, nullable=False),
          Column("revision", Integer, CheckConstraint("revision >= 1", name="revision"), nullable=False),
          Column("workspace_id", Text, nullable=False),
          Column("created_at_us", Integer, nullable=False),
          Column("memory_id", Text, nullable=False),
          Column("base_revision", Integer, nullable=False),
          Column("status", Text, CheckConstraint(f"status IN ({', '.join(repr(s) for s in STATUSES)})",
                                                 name="status"), nullable=False),
          Column("title", Text),
          Column("summary", Text),
          Column("confidence", Float),
          Column("value_before", Float, nullable=False),
          Column("value_after", Float, nullable=False),
          Column("record_hash", Text, CheckConstraint("length(record_hash) = 64", name="record_hash_len"),
                 nullable=False),
          Column("record_sealed", LargeBinary, nullable=False),
          PrimaryKeyConstraint("amendment_id", "revision"),
          Index(None, "memory_id", "status"))


def metadata() -> MetaData:
    md = schema_v2.metadata()
    add_tables(md)
    return md


def ddl_after_tables() -> list[str]:
    table = "memory_amendments"
    return [
        f"CREATE TRIGGER {table}_no_update BEFORE UPDATE ON {table} "
        f"BEGIN SELECT RAISE(ABORT, '{table} is append-only'); END",
        f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
        f"WHEN (SELECT active FROM maintenance WHERE id = 1) IS NOT 1 "
        f"BEGIN SELECT RAISE(ABORT, '{table} rows are removed only by governed retention'); END",
        "CREATE VIRTUAL TABLE memory_amendment_fts USING fts5(title, summary, content='memory_amendments', "
        "content_rowid='rowid', tokenize='porter unicode61')",
        "CREATE TRIGGER memory_amendment_fts_insert AFTER INSERT ON memory_amendments BEGIN "
        "INSERT INTO memory_amendment_fts(rowid, title, summary) VALUES (new.rowid, new.title, new.summary); END",
        "CREATE TRIGGER memory_amendment_fts_delete AFTER DELETE ON memory_amendments BEGIN "
        "INSERT INTO memory_amendment_fts(memory_amendment_fts, rowid, title, summary) "
        "VALUES ('delete', old.rowid, old.title, old.summary); END",
    ]


def seed_rows() -> dict[str, list[dict[str, object]]]:
    return {"memory_link_pairs": [{"relation": r, "source_type": s, "target_type": t} for r, s, t in LINK_PAIRS]}
