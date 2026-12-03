"""Guardrails fixed at approval: the policy's guardrails for a decision's class, kept with the decision.

Revision ID: 0004
Revises: 0003
"""

from alembic import op
from sqlalchemy import MetaData

from butler_supervisor.storage import schema_v1, schema_v4

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    reflected = MetaData(naming_convention=schema_v1.NAMING)
    reflected.reflect(bind, only=("approval_decisions",))  # the foreign key's target, as it already exists
    schema_v4.add_tables(reflected)
    reflected.tables["approval_guardrails"].create(bind)
    for statement in schema_v4.ddl_after_tables():
        op.execute(statement)


def downgrade() -> None:
    for name in ("approval_guardrails_no_update", "approval_guardrails_no_delete"):
        op.execute(f"DROP TRIGGER IF EXISTS {name}")
    op.execute("DROP TABLE IF EXISTS approval_guardrails")
