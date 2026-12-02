"""Export the process log as a standalone OCEL 2.0 SQLite file with the specification's table names.

Inside the sovereign store the tables are prefixed `ocel_`; the export strips the prefix so pm4py
(`pm4py.read_ocel2_sqlite`), ProM and other OCEL 2.0 tools open it directly. Only process-log tables are copied:
shape-only activities, attributes and object identities, never sealed records.
"""

from __future__ import annotations

import os
import re
import sqlite3
from pathlib import Path

from sqlalchemy import Engine

PREFIX = "ocel_"


def _process_tables(engine: Engine) -> list[tuple[str, str]]:
    with engine.connect() as connection:
        rows = connection.exec_driver_sql(
            "SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name LIKE 'ocel\\_%' ESCAPE '\\' "
            "ORDER BY name").all()
    return [(name, sql) for name, sql in rows]


def _rename(sql: str, names: list[str]) -> str:
    for name in sorted(names, key=len, reverse=True):
        sql = re.sub(rf"\b{re.escape(name)}\b", name[len(PREFIX):], sql)
    return sql


def export_ocel(engine: Engine, destination: Path) -> dict[str, int]:
    """Write the OCEL 2.0 file (mode 0600, replacing any existing file); return row counts per spec table."""
    tables = _process_tables(engine)
    names = [name for name, _ in tables]
    if destination.exists():
        destination.unlink()
    previous = os.umask(0o077)
    try:
        target = sqlite3.connect(destination)
    finally:
        os.umask(previous)
    counts: dict[str, int] = {}
    try:
        with engine.connect() as source:
            for name, sql in tables:
                target.execute(_rename(sql, names))
                rows = source.exec_driver_sql(f'SELECT * FROM "{name}"').all()
                if rows:
                    marks = ",".join("?" * len(rows[0]))
                    target.executemany(f'INSERT INTO "{name[len(PREFIX):]}" VALUES ({marks})', rows)
                counts[name[len(PREFIX):]] = len(rows)
        target.commit()
    finally:
        target.close()
    return counts
