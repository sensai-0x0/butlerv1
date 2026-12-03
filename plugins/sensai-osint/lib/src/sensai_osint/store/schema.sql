-- sensai-osint case store, schema version 1.
-- Person data (values of person-type entities, purposes, evidence, observation attributes, raw tool output) is
-- sealed per row with AES-256-GCM; lookups use keyed HMAC digests. Deleting a case cascades to everything it
-- owns; the audit log survives (no content) and cannot be updated or deleted.

CREATE TABLE IF NOT EXISTS schema_version (version integer PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS cases (
    case_id        text PRIMARY KEY,
    title          text NOT NULL,
    subject_kind   text NOT NULL,
    basis          text NOT NULL,
    spec_sealed    bytea NOT NULL,                -- full CaseSpec (purpose, evidence, subjects, scope)
    max_depth      integer NOT NULL CHECK (max_depth BETWEEN 1 AND 6),
    step_budget    integer NOT NULL CHECK (step_budget BETWEEN 1 AND 500),
    status         text NOT NULL CHECK (status IN ('open', 'closed')),
    authentication text NOT NULL,
    opened_at      timestamptz NOT NULL,
    closed_at      timestamptz
);

CREATE TABLE IF NOT EXISTS entities (
    entity_key   text PRIMARY KEY,
    case_id      text NOT NULL REFERENCES cases ON DELETE CASCADE,
    type         text NOT NULL,
    value_plain  text,                            -- infrastructure and organisation values
    value_sealed bytea,                           -- person-type values
    value_lookup text NOT NULL,                   -- HMAC of the normalised value
    depth        integer NOT NULL CHECK (depth >= 0),
    is_subject   boolean NOT NULL DEFAULT false,
    first_seen   timestamptz NOT NULL,
    CHECK ((value_plain IS NULL) <> (value_sealed IS NULL)),
    UNIQUE (case_id, type, value_lookup)
);
CREATE INDEX IF NOT EXISTS entities_case_depth ON entities (case_id, depth);

CREATE TABLE IF NOT EXISTS runs (
    run_id       text PRIMARY KEY,
    case_id      text NOT NULL REFERENCES cases ON DELETE CASCADE,
    tool         text NOT NULL,
    tool_version text,
    entity_key   text NOT NULL REFERENCES entities ON DELETE CASCADE,
    activity     text NOT NULL,
    outcome      text NOT NULL CHECK (outcome IN ('ran', 'paused', 'denied', 'missing_tool', 'failed')),
    started_at   timestamptz NOT NULL,
    duration_ms  integer,
    argv_hash    text,
    raw_sealed   bytea,
    findings     integer NOT NULL DEFAULT 0,
    new_entities integer NOT NULL DEFAULT 0,
    dropped      integer NOT NULL DEFAULT 0,
    quarantined  integer NOT NULL DEFAULT 0,
    note         text
);
CREATE INDEX IF NOT EXISTS runs_case_tool_entity ON runs (case_id, tool, entity_key);

CREATE TABLE IF NOT EXISTS observations (
    observation_id    bigserial PRIMARY KEY,
    case_id           text NOT NULL REFERENCES cases ON DELETE CASCADE,
    entity_key        text NOT NULL REFERENCES entities ON DELETE CASCADE,
    run_id            text NOT NULL REFERENCES runs ON DELETE CASCADE,
    attributes_sealed bytea NOT NULL,
    categories        text[] NOT NULL,
    confidence        real NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    observed_at       timestamptz NOT NULL
);

CREATE TABLE IF NOT EXISTS edges (
    case_id    text NOT NULL REFERENCES cases ON DELETE CASCADE,
    source_key text NOT NULL REFERENCES entities ON DELETE CASCADE,
    target_key text NOT NULL REFERENCES entities ON DELETE CASCADE,
    relation   text NOT NULL,
    run_id     text NOT NULL REFERENCES runs ON DELETE CASCADE,
    confidence real NOT NULL,
    PRIMARY KEY (source_key, target_key, relation)
);

CREATE TABLE IF NOT EXISTS pauses (
    pause_id       text PRIMARY KEY,
    case_id        text NOT NULL REFERENCES cases ON DELETE CASCADE,
    tool           text NOT NULL,
    entity_key     text NOT NULL REFERENCES entities ON DELETE CASCADE,
    triggers       text[] NOT NULL,
    reasons_sealed bytea NOT NULL,
    status         text NOT NULL CHECK (status IN ('pending', 'allowed', 'denied')),
    created_at     timestamptz NOT NULL,
    decided_at     timestamptz,
    decision_sealed bytea,
    authentication text
);

CREATE TABLE IF NOT EXISTS quarantine (
    quarantine_id  text PRIMARY KEY,
    case_id        text NOT NULL REFERENCES cases ON DELETE CASCADE,
    run_id         text NOT NULL REFERENCES runs ON DELETE CASCADE,
    finding_sealed bytea NOT NULL,
    reason         text NOT NULL,
    status         text NOT NULL CHECK (status IN ('pending', 'kept', 'discarded')),
    decided_at     timestamptz
);

CREATE TABLE IF NOT EXISTS tools (
    name         text PRIMARY KEY,
    version      text,
    path         text,
    installed_by text NOT NULL,
    recorded_at  timestamptz NOT NULL
);

-- Admin access: the only way in. Allow-listed by email digest in code; password set on first login.
CREATE TABLE IF NOT EXISTS admin_users (
    admin_id        text PRIMARY KEY,
    email_digest    text NOT NULL UNIQUE,
    password_hash   text NOT NULL,                -- scrypt$n$r$p$salt$hash, never the password
    created_at      timestamptz NOT NULL,
    failed_attempts integer NOT NULL DEFAULT 0,
    locked_until    timestamptz,
    session_hash    text UNIQUE,                  -- SHA-256 of the session token (the token lives in the Keychain)
    session_expires timestamptz,
    background_hash text UNIQUE,                  -- SHA-256 of the revocable background-runner token
    last_login      timestamptz
);

-- Background collection: watch targets, the cycles run for them, and every trigger decision with its signals.
CREATE TABLE IF NOT EXISTS watches (
    watch_id        text PRIMARY KEY,
    case_id         text NOT NULL REFERENCES cases ON DELETE CASCADE,
    entity_key      text NOT NULL REFERENCES entities ON DELETE CASCADE,
    subject_kind    text NOT NULL,
    playbook        text NOT NULL,
    auto            boolean NOT NULL,             -- background cycles allowed (organisations and infrastructure only)
    refresh_days    integer NOT NULL CHECK (refresh_days BETWEEN 1 AND 90),
    mentions        integer NOT NULL DEFAULT 0,   -- times Butler saw this entity again since the last cycle
    added_by        text NOT NULL,
    added_at        timestamptz NOT NULL,
    CHECK (NOT auto OR subject_kind IN ('organisation', 'infrastructure'))
);

CREATE TABLE IF NOT EXISTS cycles (
    cycle_id      text PRIMARY KEY,
    watch_id      text NOT NULL REFERENCES watches ON DELETE CASCADE,
    triggered_by  text NOT NULL CHECK (triggered_by IN ('policy', 'admin', 'supervisor')),
    reason        text NOT NULL,
    started_at    timestamptz NOT NULL,
    finished_at   timestamptz,
    steps         integer NOT NULL DEFAULT 0,
    new_entities  integer NOT NULL DEFAULT 0,
    paused        integer NOT NULL DEFAULT 0,
    denied        integer NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS trigger_decisions (
    decision_id text PRIMARY KEY,
    watch_id    text NOT NULL REFERENCES watches ON DELETE CASCADE,
    decided_at  timestamptz NOT NULL,
    source      text NOT NULL CHECK (source IN ('policy', 'supervisor')),
    decision    text NOT NULL CHECK (decision IN ('trigger', 'wait', 'needs_admin')),
    reason      text NOT NULL,
    signals     jsonb NOT NULL                    -- shape only: ages, counts, flags; never entity values
);

CREATE TABLE IF NOT EXISTS audit (
    seq        bigserial PRIMARY KEY,
    at         timestamptz NOT NULL,
    actor      text NOT NULL,
    action     text NOT NULL,
    case_id    text,
    detail     text NOT NULL,
    prev_hash  text,
    entry_hash text NOT NULL UNIQUE
);

CREATE OR REPLACE FUNCTION audit_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'audit is append-only';
END $$;
DROP TRIGGER IF EXISTS audit_no_change ON audit;
CREATE TRIGGER audit_no_change BEFORE UPDATE OR DELETE ON audit FOR EACH ROW EXECUTE FUNCTION audit_immutable();

INSERT INTO schema_version (version) VALUES (1) ON CONFLICT DO NOTHING;
