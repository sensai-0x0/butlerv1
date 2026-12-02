"""Governed retention (charter: events 180 days). The only path that may delete append-only rows.

It raises the maintenance flag, deletes old events and their process-log projection, lowers the flag and writes
an audit entry, all in one transaction, so a crash can never leave the flag raised or a purge unaudited.
"""

from __future__ import annotations

from dataclasses import dataclass

from sqlalchemy import Connection, text

from butler_supervisor.domain.primitives import ActorType
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import CATALOG

DAY_US = 86_400 * 1_000_000


@dataclass(frozen=True)
class PurgeReport:
    events: int
    dead_letters: int


def _delete_projection(connection: Connection, cutoff_us: int) -> None:
    old = "SELECT event_id FROM supervisor_events WHERE occurred_at_us < :cutoff"
    for activity in CATALOG.ACTIVITIES:
        connection.execute(text(f'DELETE FROM "ocel_event_{activity.map}" WHERE ocel_id IN ({old})'),
                           {"cutoff": cutoff_us})
    connection.execute(text(f"DELETE FROM ocel_event_object WHERE ocel_event_id IN ({old})"), {"cutoff": cutoff_us})
    connection.execute(text(f"DELETE FROM ocel_event WHERE ocel_id IN ({old})"), {"cutoff": cutoff_us})


def purge_events(store: Store, retention_days: int, clock: Clock = system_clock) -> PurgeReport:
    if retention_days < 1:
        raise ValueError("retention must be at least one day")
    cutoff = clock() - retention_days * DAY_US
    with store.engine.begin() as connection:
        connection.execute(text("UPDATE maintenance SET active = 1 WHERE id = 1"))
        _delete_projection(connection, cutoff)
        events = connection.execute(text("DELETE FROM supervisor_events WHERE occurred_at_us < :c"), {"c": cutoff})
        letters = connection.execute(text("DELETE FROM dead_letters WHERE received_at_us < :c"), {"c": cutoff})
        connection.execute(text("UPDATE maintenance SET active = 0 WHERE id = 1"))
        report = PurgeReport(events.rowcount, letters.rowcount)
        AuditLog(store, clock).append(
            connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR, action="retention.purged",
            target_type="supervisor_events", target_id=f"before-{cutoff}", correlation_id="retention",
            reason=f"events={report.events} dead_letters={report.dead_letters} days={retention_days}")
    return report
