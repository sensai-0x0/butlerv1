"""Amendment overlays: the mem_agent's edits stored beside untouched originals, searchable, linked `amends`.

Revision ID: 0003
Revises: 0002
"""

from alembic import op
from sqlalchemy import MetaData, String, column, table

from butler_supervisor.storage import schema_v1, schema_v3

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    metadata = MetaData(naming_convention=schema_v1.NAMING)
    schema_v3.add_tables(metadata)
    metadata.create_all(bind)
    for statement in schema_v3.ddl_after_tables():
        op.execute(statement)
    pairs = table("memory_link_pairs", column("relation", String), column("source_type", String),
                  column("target_type", String))
    op.bulk_insert(pairs, schema_v3.seed_rows()["memory_link_pairs"])


def downgrade() -> None:
    for name in ("memory_amendment_fts_insert", "memory_amendment_fts_delete", "memory_amendments_no_update",
                 "memory_amendments_no_delete"):
        op.execute(f"DROP TRIGGER IF EXISTS {name}")
    op.execute("DROP TABLE IF EXISTS memory_amendment_fts")
    op.execute("DROP TABLE IF EXISTS memory_amendments")
    # memory_link_pairs is permanent; lift its guard only to take back the pair this migration added.
    op.execute("DROP TRIGGER IF EXISTS memory_link_pairs_no_delete")
    for relation, source, target in schema_v3.LINK_PAIRS:
        op.execute(f"DELETE FROM memory_link_pairs WHERE relation = '{relation}' AND source_type = '{source}' "
                   f"AND target_type = '{target}'")
    op.execute("CREATE TRIGGER memory_link_pairs_no_delete BEFORE DELETE ON memory_link_pairs "
               "BEGIN SELECT RAISE(ABORT, 'memory_link_pairs is permanent'); END")
