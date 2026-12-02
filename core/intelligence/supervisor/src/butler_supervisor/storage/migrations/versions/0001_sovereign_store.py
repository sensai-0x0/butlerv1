"""Sovereign store v1: supervisory records, append-only guards, memory search, OCEL 2.0 process log.

Revision ID: 0001
Revises:
"""

from alembic import op

from butler_supervisor.storage import schema_v1

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    metadata = schema_v1.metadata()
    metadata.create_all(bind)
    for statement in schema_v1.ddl_after_tables():
        op.execute(statement)
    for table_name, rows in schema_v1.seed_rows().items():
        op.bulk_insert(metadata.tables[table_name], rows)


def downgrade() -> None:
    bind = op.get_bind()
    op.execute("DROP VIEW IF EXISTS pm_directly_follows")
    op.execute("DROP VIEW IF EXISTS pm_flat_log")
    op.execute("DROP TABLE IF EXISTS supervisor_memory_fts")
    schema_v1.metadata().drop_all(bind)
