"""Write an OcelLog as a standalone OCEL 2.0 SQLite file with the specification's table names.

pm4py (`pm4py.read_ocel2_sqlite`), ProM and other OCEL 2.0 tools open it directly. Same layout as the
Supervisor's process-log export: event / object, their *_map_type tables, one event_<Type> and
object_<Type> table per type, and the event_object / object_object relation tables.
"""

from __future__ import annotations

import os
import sqlite3
from pathlib import Path

from ..domain._common import iso
from ..domain.ocel import ACTIVITIES, OBJECT_TYPES, OcelLog

EPOCH = "1970-01-01T00:00:00+00:00"


def _create(conn: sqlite3.Connection, log: OcelLog) -> None:
    conn.executescript(
        "CREATE TABLE event (ocel_id TEXT PRIMARY KEY, ocel_type TEXT NOT NULL);"
        "CREATE TABLE event_map_type (ocel_type TEXT PRIMARY KEY, ocel_type_map TEXT NOT NULL);"
        "CREATE TABLE object (ocel_id TEXT PRIMARY KEY, ocel_type TEXT NOT NULL);"
        "CREATE TABLE object_map_type (ocel_type TEXT PRIMARY KEY, ocel_type_map TEXT NOT NULL);"
        "CREATE TABLE event_object (ocel_event_id TEXT NOT NULL, ocel_object_id TEXT NOT NULL,"
        " ocel_qualifier TEXT NOT NULL);"
        "CREATE TABLE object_object (ocel_source_id TEXT NOT NULL, ocel_target_id TEXT NOT NULL,"
        " ocel_qualifier TEXT NOT NULL);"
    )
    for name, suffix in {ACTIVITIES[e.kind] for e in log.events}:
        conn.execute("INSERT INTO event_map_type VALUES (?, ?)", (name, suffix))
        conn.execute(
            f'CREATE TABLE "event_{suffix}" (ocel_id TEXT PRIMARY KEY, ocel_time TIMESTAMP NOT NULL,'
            " source TEXT, status TEXT)"
        )
    for name, suffix in {OBJECT_TYPES[o.kind] for o in log.objects}:
        conn.execute("INSERT INTO object_map_type VALUES (?, ?)", (name, suffix))
        conn.execute(
            f'CREATE TABLE "object_{suffix}" (ocel_id TEXT NOT NULL, ocel_time TIMESTAMP NOT NULL,'
            " ocel_changed_field TEXT, label TEXT)"
        )


def write_ocel(log: OcelLog, destination: Path) -> dict[str, int]:
    """Write the file (mode 0600, replacing any existing one). Returns row counts per spec table."""
    if destination.exists():
        destination.unlink()
    destination.parent.mkdir(parents=True, exist_ok=True)
    previous = os.umask(0o077)
    try:
        conn = sqlite3.connect(destination)
    finally:
        os.umask(previous)
    try:
        _create(conn, log)
        for e in log.events:
            name, suffix = ACTIVITIES[e.kind]
            conn.execute("INSERT INTO event VALUES (?, ?)", (e.id, name))
            conn.execute(f'INSERT INTO "event_{suffix}" VALUES (?, ?, ?, ?)', (e.id, iso(e.time), e.source, e.status))
        for o in log.objects:
            name, suffix = OBJECT_TYPES[o.kind]
            conn.execute("INSERT INTO object VALUES (?, ?)", (o.id, name))
            conn.execute(f'INSERT INTO "object_{suffix}" VALUES (?, ?, NULL, ?)', (o.id, EPOCH, o.label))
        conn.executemany("INSERT INTO event_object VALUES (?, ?, ?)", sorted(log.event_objects))
        conn.executemany("INSERT INTO object_object VALUES (?, ?, ?)", sorted(log.object_objects))
        conn.commit()
    finally:
        conn.close()
    return {
        "event": len(log.events),
        "object": len(log.objects),
        "event_object": len(log.event_objects),
        "object_object": len(log.object_objects),
    }
