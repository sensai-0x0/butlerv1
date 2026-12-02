-- Engineering memory hierarchy (ADR-0011). Every persistent tier lives in schema butler_intel.
-- Working memory (task state) never reaches this database; it stays in the local session journal.

-- Search text is normalised exactly like retrieval/lexical.py tokenises ([a-z0-9]+), so the GIN
-- prefilter always returns a superset of what BM25 can score; paths such as core/chrome/ split
-- into words instead of becoming one file token. Both helpers are pure, hence IMMUTABLE.
CREATE FUNCTION butler_intel.search_text(text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$ SELECT lower(regexp_replace($1, '[^a-zA-Z0-9]+', ' ', 'g')) $$;

CREATE FUNCTION butler_intel.search_vector(title text, body text, scope text[]) RETURNS tsvector
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT setweight(to_tsvector('english'::regconfig, butler_intel.search_text(title)), 'A')
        || setweight(to_tsvector('english'::regconfig, butler_intel.search_text(body)), 'B')
        || setweight(to_tsvector('simple'::regconfig,
               butler_intel.search_text(title || ' ' || body || ' ' || array_to_string(scope, ' '))), 'D')
$$;

CREATE TABLE butler_intel.experiences (
    id            text PRIMARY KEY,
    session_id    text NOT NULL CHECK (length(session_id) BETWEEN 1 AND 200),
    kind          text NOT NULL CHECK (kind IN (
                      'session_start', 'prompt', 'tool_use', 'tool_failure', 'guard_denial', 'test_result',
                      'git_event', 'subagent_stop', 'compact', 'stop', 'session_end')),
    summary       text NOT NULL CHECK (length(summary) <= 280),
    source        text NOT NULL,
    attributes    jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(attributes) = 'object'),
    occurred_at   timestamptz NOT NULL,
    memory_type   text NOT NULL DEFAULT 'episodic' CHECK (memory_type = 'episodic'),
    memory_scope  text NOT NULL DEFAULT 'engineering_session' CHECK (memory_scope = 'engineering_session'),
    seq           bigint GENERATED ALWAYS AS IDENTITY
);
CREATE INDEX experiences_session_idx ON butler_intel.experiences (session_id, occurred_at, seq);
CREATE INDEX experiences_occurred_idx ON butler_intel.experiences (occurred_at);

CREATE TABLE butler_intel.reflections (
    id            text PRIMARY KEY,
    session_id    text NOT NULL,
    payload       jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
    created_at    timestamptz NOT NULL,
    memory_scope  text NOT NULL DEFAULT 'engineering_session' CHECK (memory_scope = 'engineering_session'),
    seq           bigint GENERATED ALWAYS AS IDENTITY
);
CREATE INDEX reflections_session_idx ON butler_intel.reflections (session_id, created_at, seq);

CREATE TABLE butler_intel.candidates (
    id              text PRIMARY KEY,
    key             text NOT NULL CHECK (key ~ '^[a-z0-9][a-z0-9./-]{2,79}$'),
    kind            text NOT NULL CHECK (kind IN ('rule', 'decision', 'pattern', 'pitfall', 'regression', 'runbook')),
    title           text NOT NULL CHECK (length(title) BETWEEN 1 AND 120),
    body            text NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
    scope           text[] NOT NULL DEFAULT '{}' CHECK (cardinality(scope) <= 10),
    confidence      double precision NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    evidence        jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'array' AND jsonb_array_length(evidence) >= 1),
    proposed_by     text NOT NULL CHECK (length(btrim(proposed_by)) > 0),
    source_session  text NOT NULL,
    supersedes_key  text CHECK (supersedes_key IS NULL OR supersedes_key = key),
    status          text NOT NULL CHECK (status IN ('pending', 'approved', 'rejected')),
    created_at      timestamptz NOT NULL,
    memory_type     text NOT NULL DEFAULT 'hypothesis' CHECK (memory_type = 'hypothesis'),
    memory_scope    text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared')
);
CREATE INDEX candidates_status_idx ON butler_intel.candidates (status, created_at);
CREATE INDEX candidates_pending_key_idx ON butler_intel.candidates (key) WHERE status = 'pending';

-- A reviewer is a named human. Agent identities are refused here as well as in governance/policy.py.
CREATE TABLE butler_intel.approvals (
    id            text PRIMARY KEY,
    candidate_id  text NOT NULL REFERENCES butler_intel.candidates (id),
    verdict       text NOT NULL CHECK (verdict IN ('approve', 'reject')),
    reviewer      text NOT NULL CHECK (
                      length(btrim(reviewer)) > 0
                      AND lower(btrim(reviewer)) !~ '^(agent:|subagent:|claude|hook:)'),
    rationale     text NOT NULL CHECK (length(btrim(rationale)) >= 5),
    decided_at    timestamptz NOT NULL,
    UNIQUE (candidate_id)
);

CREATE TABLE butler_intel.knowledge (
    id             text PRIMARY KEY,
    key            text NOT NULL CHECK (key ~ '^[a-z0-9][a-z0-9./-]{2,79}$'),
    version        integer NOT NULL CHECK (version >= 1),
    kind           text NOT NULL CHECK (kind IN ('rule', 'decision', 'pattern', 'pitfall', 'regression', 'runbook')),
    title          text NOT NULL,
    body           text NOT NULL,
    scope          text[] NOT NULL DEFAULT '{}',
    confidence     double precision NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    evidence       jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'array'),
    provenance     jsonb NOT NULL CHECK (provenance ?& ARRAY['proposed_by', 'approved_by', 'source_session',
                                                              'candidate_id', 'content_hash']),
    status         text NOT NULL CHECK (status IN ('active', 'superseded', 'retired')),
    supersedes     text REFERENCES butler_intel.knowledge (id),
    superseded_by  text REFERENCES butler_intel.knowledge (id) DEFERRABLE INITIALLY DEFERRED,
    created_at     timestamptz NOT NULL,
    memory_type    text NOT NULL CHECK (memory_type IN ('semantic', 'procedural', 'normative')),
    memory_scope   text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared'),
    search         tsvector GENERATED ALWAYS AS (butler_intel.search_vector(title, body, scope)) STORED,
    UNIQUE (key, version),
    CHECK ((status = 'superseded') = (superseded_by IS NOT NULL))
);
CREATE UNIQUE INDEX knowledge_one_active_idx ON butler_intel.knowledge (key) WHERE status = 'active';
CREATE INDEX knowledge_search_idx ON butler_intel.knowledge USING gin (search);

CREATE TABLE butler_intel.eval_reports (
    id          text PRIMARY KEY,
    dataset     text NOT NULL,
    k           integer NOT NULL CHECK (k >= 1),
    metrics     jsonb NOT NULL CHECK (jsonb_typeof(metrics) = 'object'),
    passed      boolean NOT NULL,
    created_at  timestamptz NOT NULL,
    seq         bigint GENERATED ALWAYS AS IDENTITY
);
CREATE INDEX eval_reports_dataset_idx ON butler_intel.eval_reports (dataset, created_at, seq);

-- Audit trail for every governed change; written only by triggers.
CREATE TABLE butler_intel.audit_events (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    entity      text NOT NULL,
    entity_id   text NOT NULL,
    action      text NOT NULL,
    detail      jsonb NOT NULL DEFAULT '{}'::jsonb,
    actor       text NOT NULL DEFAULT current_user,
    at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_entity_idx ON butler_intel.audit_events (entity, entity_id);

-- The whole hierarchy as one typed, queryable surface (working memory is local and absent by design).
CREATE VIEW butler_intel.memory_hierarchy AS
    SELECT 'episodic'::text AS tier, id, memory_type, memory_scope, kind AS label, NULL::text AS status,
           occurred_at AS at
      FROM butler_intel.experiences
    UNION ALL
    SELECT 'reflective', id, 'episodic', memory_scope, 'reflection', NULL, created_at
      FROM butler_intel.reflections
    UNION ALL
    SELECT 'candidate', id, memory_type, memory_scope, kind, status, created_at
      FROM butler_intel.candidates
    UNION ALL
    SELECT 'knowledge', id, memory_type, memory_scope, kind, status, created_at
      FROM butler_intel.knowledge;
