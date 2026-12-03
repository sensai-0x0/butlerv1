"""Governed memory: lifecycle on memory revisions, typed memory links, permanent loop runs.

Revision ID: 0002
Revises: 0001
"""

from alembic import op
from sqlalchemy import MetaData

from butler_supervisor.storage import schema_v2

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None

NEW_TABLES = ("memory_link_pairs", "memory_links", "loop_runs")


def upgrade() -> None:
    bind = op.get_bind()
    op.execute(schema_v2.add_lifecycle_column())
    metadata = MetaData(naming_convention=schema_v2.schema_v1.NAMING)
    schema_v2.add_tables(metadata)
    metadata.create_all(bind)
    for statement in schema_v2.ddl_after_tables():
        op.execute(statement)
    for table_name, rows in schema_v2.seed_rows().items():
        op.bulk_insert(metadata.tables[table_name], rows)


def downgrade() -> None:
    for table in schema_v2.PERMANENT + schema_v2.PURGEABLE:
        op.execute(f"DROP TRIGGER IF EXISTS {table}_no_update")
        op.execute(f"DROP TRIGGER IF EXISTS {table}_no_delete")
    op.execute("DROP TRIGGER IF EXISTS memory_links_pair")
    for table in reversed(NEW_TABLES):
        op.execute(f"DROP TABLE IF EXISTS {table}")
    op.execute("ALTER TABLE supervisor_memory DROP COLUMN lifecycle")
