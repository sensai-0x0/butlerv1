"""Phase 3: migration 0004 moves engineering memory into core records + typed tables + typed links (UUIDs)."""

from __future__ import annotations

import itertools
import uuid
from collections.abc import Iterator

import psycopg
import pytest

import pg_server
from butler_intelligence.domain.link import ALLOWED_PAIRS, LinkRelation
from butler_intelligence.domain.memory import MemoryType
from butler_intelligence.storage.postgres.connection import connect, migrate

pytestmark = pytest.mark.postgres

PROV = '{"proposed_by":"agent:x","approved_by":"alex","source_session":"s1","candidate_id":"%s","content_hash":"h"}'
EVIDENCE = '[{"kind":"experience","ref":"exp_1","note":""}]'
BODY = "Only request the allow-listed MV3 permissions; never tabs or cookies."


@pytest.fixture
def legacy_db(pg_admin_url: str) -> Iterator[psycopg.Connection]:
    """A fresh database migrated only to 0003 and filled with one row of every legacy kind."""
    name = f"bi_legacy_{uuid.uuid4().hex[:10]}"
    pg_server.admin_execute(pg_admin_url, f"CREATE DATABASE {name}")
    conn = connect(pg_server.with_dbname(pg_admin_url, name))
    try:
        migrate(conn, until="0003_memory_loops.sql")
        _seed_legacy(conn)
        yield conn
    finally:
        conn.close()
        pg_server.drop_database(pg_admin_url, name)


def _seed_legacy(conn: psycopg.Connection) -> None:
    run = conn.execute
    run(
        "INSERT INTO butler_intel.experiences (id, session_id, kind, summary, source, occurred_at)"
        " VALUES ('exp_1', 's1', 'test_result', 'tests failed', 'hook', now())"
    )
    for cid in ("cand_1", "cand_2", "cand_3"):
        run(
            "INSERT INTO butler_intel.candidates (id, key, kind, title, body, scope, confidence, evidence, proposed_by,"
            " source_session, supersedes_key, status, created_at) VALUES (%s, 'rule/mv3', 'rule', 'MV3', %s,"
            " '{core/chrome/}', 0.8, %s::jsonb, 'agent:x', 's1', %s, 'pending', now())",
            (cid, BODY, EVIDENCE, None if cid == "cand_1" else "rule/mv3"),
        )
    for aid, cid in (("appr_1", "cand_1"), ("appr_2", "cand_2")):
        run(
            "INSERT INTO butler_intel.approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
            " VALUES (%s, %s, 'approve', 'alex', 'verified', now())",
            (aid, cid),
        )
        run("UPDATE butler_intel.candidates SET status = 'approved' WHERE id = %s", (cid,))
    with conn.transaction():
        run(
            "INSERT INTO butler_intel.knowledge (id, key, version, kind, title, body, scope, confidence, evidence,"
            " provenance, status, created_at, memory_type) VALUES ('kn_1', 'rule/mv3', 1, 'rule', 'MV3', %s,"
            " '{core/chrome/}', 0.8, %s::jsonb, %s::jsonb, 'active', now(), 'normative')",
            (BODY, EVIDENCE, PROV % "cand_1"),
        )
        run("UPDATE butler_intel.knowledge SET status = 'superseded', superseded_by = 'kn_2' WHERE id = 'kn_1'")
        run(
            "INSERT INTO butler_intel.knowledge (id, key, version, kind, title, body, scope, confidence, evidence,"
            " provenance, status, supersedes, created_at, memory_type) VALUES ('kn_2', 'rule/mv3', 2, 'rule',"
            " 'MV3 v2', %s, '{core/chrome/}', 0.8, %s::jsonb, %s::jsonb, 'active', 'kn_1', now(), 'normative')",
            (BODY, EVIDENCE, PROV % "cand_2"),
        )
    run(
        "INSERT INTO butler_intel.reflections (id, session_id, payload, created_at) VALUES ('refl_1', 's1',"
        ' \'{"experience_count":1,"failure_count":1,"tools_used":[],"files_touched":[],'
        '"highlights":[],"candidate_ids":["cand_3"]}\'::jsonb, now())'
    )
    run(
        "INSERT INTO butler_intel.phase_reviews (id, phase, window_start, window_end, metrics, insights,"
        " candidate_ids, created_by, created_at) VALUES ('phase_1', 'M3', now(), now(), '{}'::jsonb, '[]'::jsonb,"
        " '{cand_3}', 'alex', now())"
    )


def _links(conn: psycopg.Connection) -> set[tuple[str, str, str]]:
    rows = conn.execute(
        "SELECT s.ref AS s, t.ref AS t, l.relation FROM butler_intel.memory_links l"
        " JOIN butler_intel.memory_records s ON s.id = l.source_id"
        " JOIN butler_intel.memory_records t ON t.id = l.target_id"
    ).fetchall()
    return {(r["s"], r["t"], r["relation"]) for r in rows}


def test_every_legacy_row_moves_with_a_uuid_and_its_links(legacy_db: psycopg.Connection) -> None:
    assert migrate(legacy_db, until="0004_typed_memory_records.sql") == ["0004_typed_memory_records.sql"]
    rows = legacy_db.execute(
        "SELECT ref, id, memory_type, authority FROM butler_intel.memory_records ORDER BY ref"
    ).fetchall()
    by_ref = {r["ref"]: r for r in rows}
    assert set(by_ref) == {"exp_1", "cand_1", "cand_2", "cand_3", "kn_1", "kn_2", "refl_1", "phase_1"}
    assert all(isinstance(r["id"], uuid.UUID) for r in rows)
    assert by_ref["exp_1"]["memory_type"] == "episodic" and by_ref["exp_1"]["authority"] == "observed"
    assert by_ref["cand_3"]["authority"] == "provisional" and by_ref["cand_1"]["authority"] == "approved"
    assert by_ref["kn_1"]["authority"] == "superseded" and by_ref["kn_2"]["memory_type"] == "normative"
    assert by_ref["phase_1"]["memory_type"] == "semantic" and by_ref["refl_1"]["authority"] == "derived"
    assert _links(legacy_db) == {
        ("exp_1", "cand_1", "evidence_for"),
        ("exp_1", "cand_2", "evidence_for"),
        ("exp_1", "cand_3", "evidence_for"),
        ("exp_1", "kn_1", "evidence_for"),
        ("exp_1", "kn_2", "evidence_for"),
        ("cand_1", "kn_1", "promoted_to"),
        ("cand_2", "kn_2", "promoted_to"),
        ("kn_2", "kn_1", "supersedes"),
        ("cand_3", "refl_1", "derived_from"),
        ("cand_3", "phase_1", "derived_from"),
    }


def test_old_names_are_read_only_views_with_the_same_data(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db, until="0009_agent_memory.sql")  # the compatibility window, retired by 0010
    assert legacy_db.execute("SELECT count(*) AS n FROM butler_intel.experiences").fetchone()["n"] == 1
    assert legacy_db.execute("SELECT count(*) AS n FROM butler_intel.candidates").fetchone()["n"] == 3
    knowledge = legacy_db.execute("SELECT id, status FROM butler_intel.knowledge ORDER BY version").fetchall()
    assert [(k["id"], k["status"]) for k in knowledge] == [("kn_1", "superseded"), ("kn_2", "active")]
    kinds = legacy_db.execute(
        "SELECT table_name, table_type FROM information_schema.tables WHERE table_schema = 'butler_intel'"
        " AND table_name IN ('experiences', 'candidates', 'knowledge')"
    ).fetchall()
    assert {k["table_type"] for k in kinds} == {"VIEW"}
    for sql in (
        "DELETE FROM butler_intel.experiences",
        "UPDATE butler_intel.candidates SET title = 'x'",
        "DELETE FROM butler_intel.knowledge",
    ):
        with pytest.raises(psycopg.errors.InsufficientPrivilege, match="read-only"):
            legacy_db.execute(sql)


def test_compatibility_views_are_retired_and_typed_names_remain(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    names = {
        r["table_name"]
        for r in legacy_db.execute(
            "SELECT table_name FROM information_schema.tables WHERE table_schema = 'butler_intel'"
        ).fetchall()
    }
    assert not names & {"experiences", "candidates", "knowledge"}
    assert {"memory_records", "episodes", "hypotheses", "knowledge_versions", "memory_hierarchy"} <= names
    rows = legacy_db.execute("SELECT id, status FROM butler_intel.knowledge_versions ORDER BY version").fetchall()
    assert [(r["id"], r["status"]) for r in rows] == [("kn_1", "superseded"), ("kn_2", "active")]


def test_approvals_now_reference_hypotheses(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    with pytest.raises(psycopg.errors.ForeignKeyViolation):
        legacy_db.execute(
            "INSERT INTO butler_intel.approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
            " VALUES ('appr_x', 'cand_missing', 'approve', 'alex', 'verified', now())"
        )


def test_records_keep_history_and_expire_only_observed_episodes(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    with pytest.raises(psycopg.errors.InsufficientPrivilege, match="kept"):
        legacy_db.execute("DELETE FROM butler_intel.memory_records WHERE ref = 'kn_2'")
    with pytest.raises(psycopg.errors.CheckViolation, match="immutable"):
        legacy_db.execute("UPDATE butler_intel.memory_records SET memory_type = 'semantic' WHERE ref = 'kn_2'")
    legacy_db.execute("DELETE FROM butler_intel.memory_records WHERE ref = 'exp_1'")
    assert legacy_db.execute("SELECT count(*) AS n FROM butler_intel.episodes").fetchone()["n"] == 0
    assert ("exp_1", "cand_1", "evidence_for") not in _links(legacy_db)  # links go with the expired episode


def test_status_changes_keep_authority_in_step(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    legacy_db.execute("UPDATE butler_intel.hypotheses SET status = 'rejected' WHERE id = 'cand_3'")
    legacy_db.execute("UPDATE butler_intel.norms SET status = 'retired' WHERE id = 'kn_2'")
    rows = legacy_db.execute(
        "SELECT ref, authority FROM butler_intel.memory_records WHERE ref IN ('cand_3', 'kn_2')"
    ).fetchall()
    assert {r["ref"]: r["authority"] for r in rows} == {"cand_3": "rejected", "kn_2": "retired"}


def test_a_key_belongs_to_one_memory_type(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    with pytest.raises(psycopg.errors.ForeignKeyViolation), legacy_db.transaction():
        legacy_db.execute(
            "WITH r AS (INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle,"
            " created_at) VALUES ('kn_x', 'procedural', 'engineering_shared', 'approved', 'until_superseded', now())"
            " RETURNING id, ref) INSERT INTO butler_intel.procedures (record_id, id, key, version, kind, title, body,"
            " confidence, evidence, provenance, status, created_at) SELECT r.id, r.ref, 'rule/mv3', 9, 'pattern',"
            f" 't', 'b', 0.5, '[]'::jsonb, '{PROV % 'cand_1'}'::jsonb, 'active', now() FROM r"
        )


def test_database_link_pairs_match_the_domain(legacy_db: psycopg.Connection) -> None:
    migrate(legacy_db)
    for relation, source, target in itertools.product(LinkRelation, MemoryType, MemoryType):
        allowed = legacy_db.execute(
            "SELECT butler_intel.link_pair_allowed(%s, %s, %s) AS ok", (relation.value, source.value, target.value)
        ).fetchone()["ok"]
        assert allowed == ((source, target) in ALLOWED_PAIRS[relation]), (relation, source, target)
    with pytest.raises(psycopg.errors.CheckViolation, match="cannot join"):
        legacy_db.execute(
            "INSERT INTO butler_intel.memory_links (source_id, target_id, relation) SELECT s.id, t.id, 'promoted_to'"
            " FROM butler_intel.memory_records s, butler_intel.memory_records t"
            " WHERE s.ref = 'exp_1' AND t.ref = 'kn_2'"
        )
