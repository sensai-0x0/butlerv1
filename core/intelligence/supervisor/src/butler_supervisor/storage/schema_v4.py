"""Frozen schema v4 of the sovereign store: schema v3 plus guardrails fixed at approval (migration 0004). Never edit
after release.

Adds `approval_guardrails`: the guardrails policy set for a proposal's approval class at the moment the person
approved it (ADR-0022, "guardrails are fixed at approval"). Post-promotion monitoring reads these, not the policy
of the day, so a later policy change can neither loosen nor tighten a running change's guardrails. Permanent and
append-only, like the approvals it belongs to (governance retention is null).

Values are literal copies, not imports, so later domain changes can never alter this frozen schema.
"""

from __future__ import annotations

from sqlalchemy import CheckConstraint, Column, ForeignKey, Integer, MetaData, Table, Text

from butler_supervisor.storage import schema_v3

REVISION = "0004"


def add_tables(md: MetaData) -> None:
    Table("approval_guardrails", md,
          Column("approval_id", Text, ForeignKey("approval_decisions.approval_id"), primary_key=True),
          Column("approval_class", Text, nullable=False),
          Column("guardrails_json", Text, CheckConstraint("json_valid(guardrails_json)", name="guardrails_json"),
                 nullable=False),
          Column("recorded_at_us", Integer, nullable=False))


def metadata() -> MetaData:
    md = schema_v3.metadata()
    add_tables(md)
    return md


def ddl_after_tables() -> list[str]:
    table = "approval_guardrails"
    return [
        f"CREATE TRIGGER {table}_no_update BEFORE UPDATE ON {table} "
        f"BEGIN SELECT RAISE(ABORT, '{table} is append-only'); END",
        f"CREATE TRIGGER {table}_no_delete BEFORE DELETE ON {table} "
        f"BEGIN SELECT RAISE(ABORT, '{table} is permanent'); END",
    ]
