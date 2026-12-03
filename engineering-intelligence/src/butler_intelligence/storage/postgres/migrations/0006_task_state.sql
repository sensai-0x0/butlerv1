-- Engineering Memory Phase 5: task-state memory (butlers-memory.md, type 6) — what is happening now.
-- Current state lives here; the events that shaped it are episodes linked with `produced`.

ALTER TABLE butler_intel.episodes
    DROP CONSTRAINT episodes_kind_check,
    ADD CONSTRAINT episodes_kind_check CHECK (kind IN (
        'session_start', 'prompt', 'tool_use', 'tool_failure', 'guard_denial', 'test_result',
        'git_event', 'subagent_stop', 'compact', 'stop', 'session_end', 'decision', 'task'));

CREATE TABLE butler_intel.tasks (
    record_id     uuid PRIMARY KEY,
    id            text NOT NULL UNIQUE CHECK (id ~ '^task_[0-9a-f]{16}$'),
    title         text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 140),
    session_id    text NOT NULL,
    owner         text NOT NULL DEFAULT '',
    status        text NOT NULL CHECK (status IN ('active', 'blocked', 'interrupted', 'done', 'abandoned')),
    parent_id     text REFERENCES butler_intel.tasks (id) ON DELETE SET NULL,
    blockers      text[] NOT NULL DEFAULT '{}' CHECK (cardinality(blockers) <= 5),
    checkpoint    text NOT NULL DEFAULT '' CHECK (length(checkpoint) <= 280),
    created_at    timestamptz NOT NULL,
    updated_at    timestamptz NOT NULL,
    closed_at     timestamptz,
    memory_type   text NOT NULL DEFAULT 'task_state' CHECK (memory_type = 'task_state'),
    memory_scope  text NOT NULL DEFAULT 'engineering_session' CHECK (memory_scope = 'engineering_session'),
    CHECK ((status IN ('done', 'abandoned')) = (closed_at IS NOT NULL)),
    CHECK (parent_id IS NULL OR parent_id <> id),
    FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type)
        ON DELETE CASCADE
);
CREATE INDEX tasks_open_idx ON butler_intel.tasks (status, updated_at)
    WHERE status IN ('active', 'blocked', 'interrupted');
CREATE INDEX tasks_closed_idx ON butler_intel.tasks (closed_at) WHERE closed_at IS NOT NULL;

DO $$
BEGIN
    REVOKE ALL ON butler_intel.tasks FROM PUBLIC;
    GRANT SELECT, INSERT, UPDATE ON butler_intel.tasks TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
