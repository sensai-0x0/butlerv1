-- Three memory loops (ADR-0013): fast-loop decisions reach the episodic tier, and the phase loop
-- keeps an append-only review per milestone.

ALTER TABLE butler_intel.experiences
    DROP CONSTRAINT experiences_kind_check,
    ADD CONSTRAINT experiences_kind_check CHECK (kind IN (
        'session_start', 'prompt', 'tool_use', 'tool_failure', 'guard_denial', 'test_result',
        'git_event', 'subagent_stop', 'compact', 'stop', 'session_end', 'decision'));

CREATE TABLE butler_intel.phase_reviews (
    id             text PRIMARY KEY,
    phase          text NOT NULL CHECK (phase ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$'),
    window_start   timestamptz NOT NULL,
    window_end     timestamptz NOT NULL CHECK (window_end >= window_start),
    metrics        jsonb NOT NULL CHECK (jsonb_typeof(metrics) = 'object'),
    insights       jsonb NOT NULL CHECK (jsonb_typeof(insights) = 'array'),
    candidate_ids  text[] NOT NULL DEFAULT '{}',
    created_by     text NOT NULL CHECK (length(btrim(created_by)) > 0),
    created_at     timestamptz NOT NULL,
    memory_type    text NOT NULL DEFAULT 'semantic' CHECK (memory_type = 'semantic'),
    memory_scope   text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared'),
    seq            bigint GENERATED ALWAYS AS IDENTITY
);
CREATE INDEX phase_reviews_phase_idx ON butler_intel.phase_reviews (phase, created_at, seq);
CREATE INDEX phase_reviews_created_idx ON butler_intel.phase_reviews (created_at, seq);

CREATE TRIGGER phase_reviews_append_only BEFORE UPDATE OR DELETE ON butler_intel.phase_reviews
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();

-- Same shape-not-content audit as 0002, now also recording which phase a review belongs to.
CREATE OR REPLACE FUNCTION butler_intel.audit_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    INSERT INTO butler_intel.audit_events (entity, entity_id, action, detail)
    SELECT TG_TABLE_NAME, NEW.id, lower(TG_OP), coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
      FROM jsonb_each(to_jsonb(NEW)) AS f
     WHERE f.key IN ('key', 'version', 'status', 'candidate_id', 'verdict', 'reviewer', 'superseded_by', 'phase');
    RETURN NEW;
END $$;

CREATE TRIGGER phase_reviews_audit AFTER INSERT ON butler_intel.phase_reviews
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();

CREATE OR REPLACE VIEW butler_intel.memory_hierarchy AS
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
      FROM butler_intel.knowledge
    UNION ALL
    SELECT 'phase', id, memory_type, memory_scope, phase, NULL, created_at
      FROM butler_intel.phase_reviews;

DO $$
BEGIN
    REVOKE ALL ON butler_intel.phase_reviews FROM PUBLIC;
    GRANT SELECT, INSERT ON butler_intel.phase_reviews TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
