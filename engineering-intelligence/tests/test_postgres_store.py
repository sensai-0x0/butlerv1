"""Postgres adapter: migrations, and governance the database enforces even if application code is bypassed."""

from __future__ import annotations

import psycopg
import pytest

from butler_intelligence.application import StorageUnavailable, Workspace, open_workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.supersede_knowledge import propose_supersession
from butler_intelligence.config import load_config
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.memory import MemoryTier
from butler_intelligence.retrieval.lexical import query_terms
from butler_intelligence.storage.postgres import PostgresStore, redacted
from butler_intelligence.storage.postgres.connection import (
    MigrationError,
    connect,
    migrate,
    migration_files,
)
from butler_intelligence.storage.postgres.repositories import tsquery_for
from conftest import make_candidate

pytestmark = pytest.mark.postgres


@pytest.fixture
def pg(pg_url: str, tmp_path, clock) -> Workspace:
    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        yield ws


def _conn(ws: Workspace) -> psycopg.Connection:
    assert isinstance(ws.store, PostgresStore)
    return ws.store.conn


def _approved(ws: Workspace) -> str:
    return approve(ws, propose(ws, make_candidate()).id, "alex", "verified rule").id


def test_migrations_are_idempotent_and_checksummed(pg: Workspace) -> None:
    conn = _conn(pg)
    assert migrate(conn) == []
    assert pg.store.describe()["migrations"] == [name for name, _ in migration_files()]
    conn.execute("UPDATE butler_intel.schema_migrations SET checksum = 'x' WHERE name = %s", (migration_files()[0][0],))
    with pytest.raises(MigrationError, match="changed after it was applied"):
        migrate(conn)


def test_unknown_migration_in_database_is_refused(pg: Workspace) -> None:
    _conn(pg).execute("INSERT INTO butler_intel.schema_migrations (name, checksum) VALUES ('9999_future.sql', 'x')")
    with pytest.raises(MigrationError, match="does not know"):
        migrate(_conn(pg))


def test_knowledge_content_is_immutable_and_never_deleted(pg: Workspace) -> None:
    item_id = _approved(pg)
    conn = _conn(pg)
    with pytest.raises(psycopg.errors.CheckViolation, match="immutable"):
        conn.execute("UPDATE butler_intel.norms SET body = 'rewritten history' WHERE id = %s", (item_id,))
    with pytest.raises(psycopg.errors.InsufficientPrivilege, match="append-only"):
        conn.execute("DELETE FROM butler_intel.norms WHERE id = %s", (item_id,))
    conn.execute("UPDATE butler_intel.norms SET status = 'retired' WHERE id = %s", (item_id,))
    with pytest.raises(psycopg.errors.CheckViolation, match="cannot change status"):
        conn.execute("UPDATE butler_intel.norms SET status = 'active' WHERE id = %s", (item_id,))


def test_candidates_decide_once_and_approvals_are_append_only(pg: Workspace) -> None:
    cand = propose(pg, make_candidate())
    approve(pg, cand.id, "alex", "verified rule")
    conn = _conn(pg)
    with pytest.raises(psycopg.errors.CheckViolation, match="already approved"):
        conn.execute("UPDATE butler_intel.hypotheses SET status = 'pending' WHERE id = %s", (cand.id,))
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        conn.execute("UPDATE butler_intel.approvals SET reviewer = 'mallory'")
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        conn.execute("DELETE FROM butler_intel.hypotheses")


def test_database_refuses_agent_reviewers_even_when_policy_is_bypassed(pg: Workspace) -> None:
    cand = propose(pg, make_candidate())
    with pytest.raises(psycopg.errors.CheckViolation):
        _conn(pg).execute(
            "INSERT INTO butler_intel.approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
            " VALUES ('appr_x', %s, 'approve', 'Claude-Code', 'looks good', now())",
            (cand.id,),
        )


def test_product_scopes_are_refused_by_the_engineering_store(pg: Workspace) -> None:
    with pytest.raises(psycopg.errors.CheckViolation):
        _conn(pg).execute(
            "WITH r AS (INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle,"
            " created_at) VALUES ('exp_x', 'episodic', 'engineering_session', 'observed', 'retained_30_days', now())"
            " RETURNING id, ref) INSERT INTO butler_intel.episodes (record_id, id, session_id, kind, summary, source,"
            " occurred_at, memory_scope) SELECT r.id, r.ref, 's', 'prompt', 'ok', 'hook', now(), 'product_user' FROM r"
        )


def test_one_active_version_per_key_is_a_database_constraint(pg: Workspace) -> None:
    _approved(pg)
    with pytest.raises(psycopg.errors.UniqueViolation):
        _conn(pg).execute(
            "WITH r AS (INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle,"
            " created_at) VALUES ('kn_dup', 'normative', 'engineering_shared', 'approved', 'until_superseded', now())"
            " RETURNING id, ref) INSERT INTO butler_intel.norms (record_id, id, key, version, kind, title, body,"
            " confidence, evidence, provenance, status, created_at) SELECT r.id, r.ref, n.key, 99, n.kind, n.title,"
            " n.body, n.confidence, n.evidence, n.provenance, 'active', now() FROM r, butler_intel.norms n LIMIT 1"
        )


def test_governed_changes_are_audited_without_content(pg: Workspace) -> None:
    first = _approved(pg)
    approve(
        pg,
        propose_supersession(
            pg,
            "rule/mv3-permissions",
            "MV3 allow-list v2",
            "Also allow offscreen for audio playback only; still no tabs or cookies.",
            "agent:test",
            "s2",
            (Evidence(EvidenceKind.COMMIT, "abc"),),
        ).id,
        "alex",
        "updated rule",
    )
    rows = _conn(pg).execute("SELECT entity, action, detail FROM butler_intel.audit_events ORDER BY id").fetchall()
    entities = [(r["entity"], r["action"]) for r in rows]
    assert ("approvals", "insert") in entities and ("norms", "update") in entities  # rules live in norms
    assert all("body" not in r["detail"] and "title" not in r["detail"] for r in rows)
    superseded = [r for r in rows if r["entity"] == "norms" and r["detail"].get("status") == "superseded"]
    assert superseded and superseded[0]["detail"]["superseded_by"] != first


def test_agent_role_can_propose_but_never_approve(pg: Workspace) -> None:
    cand = propose(pg, make_candidate())
    conn = _conn(pg)
    with conn.transaction():
        conn.execute("SET LOCAL ROLE butler_intel_agent")
        conn.execute("SELECT count(*) FROM butler_intel.knowledge_versions")
        conn.execute(
            "WITH r AS (INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle,"
            " created_at) VALUES ('exp_agent', 'episodic', 'engineering_session', 'observed', 'retained_30_days',"
            " now())"
            " RETURNING id, ref) INSERT INTO butler_intel.episodes (record_id, id, session_id, kind, summary, source,"
            " occurred_at) SELECT r.id, r.ref, 's', 'prompt', 'ok', 'hook', now() FROM r"
        )
    for sql in (
        "INSERT INTO butler_intel.approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
        f" VALUES ('appr_a', '{cand.id}', 'approve', 'alex', 'sneaky', now())",
        f"UPDATE butler_intel.hypotheses SET status = 'approved' WHERE id = '{cand.id}'",
    ):
        with pytest.raises(psycopg.errors.InsufficientPrivilege), conn.transaction():
            conn.execute("SET LOCAL ROLE butler_intel_agent")
            conn.execute(sql)


def test_search_prefilter_is_a_superset_of_bm25_matches(pg: Workspace) -> None:
    _approved(pg)
    item = pg.knowledge.active()[0]
    for query in ("nativeMessaging", "chrome", "core/chrome/ permissions", "only request storage"):
        assert item.id in pg.knowledge.search(query_terms(query)), query
    assert pg.knowledge.search(query_terms("unrelated words entirely")) == []
    assert pg.knowledge.search([]) == []
    assert tsquery_for(["ok", "drop'table", "a|b", "x&y"]) == "ok"


def test_tier_counts_and_hierarchy_view(pg: Workspace) -> None:
    _approved(pg)
    propose(pg, make_candidate(key="pitfall/flaky-bridge", title="Flaky bridge test", body="x" * 30))
    counts = pg.store.tier_counts()
    assert counts[MemoryTier.KNOWLEDGE] == {"active": 1}
    assert counts[MemoryTier.CANDIDATE] == {"approved": 1, "pending": 1}
    rows = (
        _conn(pg)
        .execute("SELECT tier, memory_type, memory_scope FROM butler_intel.memory_hierarchy ORDER BY tier")
        .fetchall()
    )
    assert {(r["tier"], r["memory_type"], r["memory_scope"]) for r in rows} == {
        ("candidate", "hypothesis", "engineering_shared"),
        ("knowledge", "normative", "engineering_shared"),
    }


def test_open_workspace_errors_are_clear_and_secret_free(tmp_path) -> None:
    with pytest.raises(StorageUnavailable, match="BUTLER_INTEL_DATABASE_URL is not set"):
        open_workspace(load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path)}))
    url = "postgresql://bob:hunter2@127.0.0.1:1/nope?connect_timeout=1"
    with pytest.raises(StorageUnavailable) as err:
        open_workspace(load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": url}))
    assert "hunter2" not in str(err.value) and "bob@127.0.0.1:1/nope" in str(err.value)
    assert redacted("not a url ===") == "<unparseable database url>"
    assert "hunter2" not in repr(load_config(env={"BUTLER_INTEL_DATABASE_URL": url}, cwd=tmp_path))


def test_connection_applies_timeouts(pg_url: str) -> None:
    with connect(pg_url) as conn:
        assert conn.execute("SHOW statement_timeout").fetchone()["statement_timeout"] == "10s"
        assert conn.info.parameter_status("application_name") == "butler-intel"
