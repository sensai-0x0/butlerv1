"""Programmatic Alembic: no alembic.ini, migrations shipped inside the package."""

from __future__ import annotations

from pathlib import Path

from alembic import command
from alembic.config import Config
from alembic.util import CommandError
from alembic.runtime.migration import MigrationContext
from alembic.script import ScriptDirectory
from sqlalchemy import Engine

MIGRATIONS = Path(__file__).resolve().parent / "migrations"


def config(engine: Engine) -> Config:
    cfg = Config()
    cfg.set_main_option("script_location", str(MIGRATIONS))
    cfg.attributes["engine"] = engine
    return cfg


def upgrade(engine: Engine, target: str = "head") -> None:
    command.upgrade(config(engine), target)


def downgrade(engine: Engine, target: str) -> None:
    command.downgrade(config(engine), target)


def current(engine: Engine) -> str | None:
    with engine.connect() as connection:
        return MigrationContext.configure(connection).get_current_revision()


def known(engine: Engine, revision: str) -> bool:
    """Whether this build ships the migration `revision` (a store migrated by a newer build has one it does not)."""
    try:
        return ScriptDirectory.from_config(config(engine)).get_revision(revision) is not None
    except CommandError:
        return False


def head(engine: Engine) -> str | None:
    return ScriptDirectory.from_config(config(engine)).get_current_head()
