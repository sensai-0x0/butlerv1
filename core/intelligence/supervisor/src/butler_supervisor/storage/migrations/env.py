"""Alembic environment: always runs against the engine the caller passes (never a URL from config)."""

from __future__ import annotations

from alembic import context

from butler_supervisor.storage.schema import METADATA

engine = context.config.attributes["engine"]
with engine.connect() as connection:
    context.configure(connection=connection, target_metadata=METADATA, render_as_batch=True)
    with context.begin_transaction():
        context.run_migrations()
    connection.commit()
