CREATE TABLE IF NOT EXISTS experiences (
    id TEXT PRIMARY KEY,
    session_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    summary TEXT NOT NULL,
    source TEXT NOT NULL,
    attributes TEXT NOT NULL DEFAULT '{}',
    occurred_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_experiences_session ON experiences (session_id, occurred_at);
CREATE INDEX IF NOT EXISTS idx_experiences_occurred ON experiences (occurred_at);

CREATE TABLE IF NOT EXISTS candidates (
    id TEXT PRIMARY KEY,
    key TEXT NOT NULL,
    kind TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    scope TEXT NOT NULL DEFAULT '[]',
    confidence REAL NOT NULL,
    evidence TEXT NOT NULL DEFAULT '[]',
    proposed_by TEXT NOT NULL,
    source_session TEXT NOT NULL,
    supersedes_key TEXT,
    status TEXT NOT NULL,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_candidates_status ON candidates (status, created_at);

CREATE TABLE IF NOT EXISTS knowledge (
    id TEXT PRIMARY KEY,
    key TEXT NOT NULL,
    version INTEGER NOT NULL,
    kind TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    scope TEXT NOT NULL DEFAULT '[]',
    confidence REAL NOT NULL,
    evidence TEXT NOT NULL DEFAULT '[]',
    provenance TEXT NOT NULL,
    status TEXT NOT NULL,
    supersedes TEXT,
    superseded_by TEXT,
    created_at TEXT NOT NULL,
    UNIQUE (key, version)
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_knowledge_one_active ON knowledge (key) WHERE status = 'active';

CREATE TABLE IF NOT EXISTS approvals (
    id TEXT PRIMARY KEY,
    candidate_id TEXT NOT NULL REFERENCES candidates (id),
    verdict TEXT NOT NULL,
    reviewer TEXT NOT NULL,
    rationale TEXT NOT NULL,
    decided_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS reflections (
    id TEXT PRIMARY KEY,
    session_id TEXT NOT NULL,
    payload TEXT NOT NULL,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_reflections_session ON reflections (session_id);

CREATE TABLE IF NOT EXISTS eval_reports (
    id TEXT PRIMARY KEY,
    dataset TEXT NOT NULL,
    k INTEGER NOT NULL,
    metrics TEXT NOT NULL,
    passed INTEGER NOT NULL,
    created_at TEXT NOT NULL
);
