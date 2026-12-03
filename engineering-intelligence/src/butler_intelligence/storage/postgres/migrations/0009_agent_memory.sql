-- Engineering Memory Phase 10: agent-specific memory. A record may belong to one specialist agent
-- (retrieved only by it); NULL means shared. Rules and decisions are always shared: a constraint needs
-- one home every agent reads, so norms refuse an agent.

-- Fire any deferred checks queued earlier in this transaction; ALTER TABLE refuses pending trigger events.
SET CONSTRAINTS ALL IMMEDIATE;

ALTER TABLE butler_intel.hypotheses ADD COLUMN agent text CHECK (agent ~ '^[a-z0-9][a-z0-9-]{1,39}$'),
    ADD CHECK (agent IS NULL OR kind NOT IN ('rule', 'decision'));
ALTER TABLE butler_intel.semantic_facts ADD COLUMN agent text CHECK (agent ~ '^[a-z0-9][a-z0-9-]{1,39}$');
ALTER TABLE butler_intel.procedures ADD COLUMN agent text CHECK (agent ~ '^[a-z0-9][a-z0-9-]{1,39}$');
ALTER TABLE butler_intel.norms ADD COLUMN agent text CHECK (agent IS NULL);

-- The agent is part of a record's content: immutable once written.
CREATE OR REPLACE FUNCTION butler_intel.guard_knowledge_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF (NEW.id, NEW.key, NEW.version, NEW.kind, NEW.title, NEW.body, NEW.scope, NEW.confidence, NEW.evidence,
        NEW.provenance, NEW.supersedes, NEW.created_at, NEW.memory_type, NEW.memory_scope, NEW.agent)
       IS DISTINCT FROM
       (OLD.id, OLD.key, OLD.version, OLD.kind, OLD.title, OLD.body, OLD.scope, OLD.confidence, OLD.evidence,
        OLD.provenance, OLD.supersedes, OLD.created_at, OLD.memory_type, OLD.memory_scope, OLD.agent) THEN
        RAISE EXCEPTION 'knowledge % is immutable; propose a superseding version instead', OLD.id
            USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status <> 'active' AND NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'knowledge % is % and cannot change status', OLD.id, OLD.status
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION butler_intel.guard_candidate_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF (NEW.id, NEW.key, NEW.kind, NEW.title, NEW.body, NEW.scope, NEW.confidence, NEW.evidence, NEW.proposed_by,
        NEW.source_session, NEW.supersedes_key, NEW.created_at, NEW.agent)
       IS DISTINCT FROM
       (OLD.id, OLD.key, OLD.kind, OLD.title, OLD.body, OLD.scope, OLD.confidence, OLD.evidence, OLD.proposed_by,
        OLD.source_session, OLD.supersedes_key, OLD.created_at, OLD.agent) THEN
        RAISE EXCEPTION 'candidate % content is immutable', OLD.id USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF OLD.status IN ('approved', 'rejected') THEN
            RAISE EXCEPTION 'candidate % was already %', OLD.id, OLD.status USING ERRCODE = 'check_violation';
        END IF;
        IF NOT butler_intel.hypothesis_transition_allowed(OLD.status, NEW.status) THEN
            RAISE EXCEPTION 'candidate % cannot move from % to %', OLD.id, OLD.status, NEW.status
                USING ERRCODE = 'check_violation';
        END IF;
        IF NEW.status IN ('approved', 'rejected')
           AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'butler_intel_reviewer')
           AND NOT pg_has_role(current_user, 'butler_intel_reviewer', 'MEMBER') THEN
            RAISE EXCEPTION 'only a reviewer may % candidate %', NEW.status, OLD.id
                USING ERRCODE = 'insufficient_privilege';
        END IF;
    END IF;
    RETURN NEW;
END $$;

-- Views that list the knowledge columns are rebuilt to include `agent`.
DROP VIEW butler_intel.memory_hierarchy;
DROP VIEW butler_intel.knowledge;
DROP VIEW butler_intel.knowledge_versions;

CREATE VIEW butler_intel.knowledge_versions AS
    SELECT * FROM butler_intel.semantic_facts
    UNION ALL SELECT * FROM butler_intel.procedures
    UNION ALL SELECT * FROM butler_intel.norms;
CREATE VIEW butler_intel.knowledge AS SELECT * FROM butler_intel.knowledge_versions;
CREATE TRIGGER knowledge_read_only INSTEAD OF INSERT OR UPDATE OR DELETE ON butler_intel.knowledge
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_view_write();

CREATE VIEW butler_intel.memory_hierarchy AS
    SELECT CASE
               WHEN r.memory_type = 'hypothesis' THEN 'candidate'
               WHEN r.memory_type = 'task_state' THEN 'working'
               WHEN p.id IS NOT NULL THEN 'phase'
               WHEN f.id IS NOT NULL THEN 'reflective'
               WHEN r.memory_type = 'episodic' THEN 'episodic'
               ELSE 'knowledge'
           END AS tier,
           r.ref AS id, r.id AS record_id, r.memory_type, r.memory_scope, r.authority, r.lifecycle,
           coalesce(e.kind, h.kind, k.kind,
                    CASE WHEN f.id IS NOT NULL THEN 'reflection' WHEN p.id IS NOT NULL THEN 'phase_review' END)
               AS label,
           coalesce(h.status, k.status) AS status, coalesce(h.agent, k.agent) AS agent, r.created_at AS at
      FROM butler_intel.memory_records r
      LEFT JOIN butler_intel.episodes e ON e.record_id = r.id
      LEFT JOIN butler_intel.hypotheses h ON h.record_id = r.id
      LEFT JOIN butler_intel.knowledge_versions k ON k.record_id = r.id
      LEFT JOIN butler_intel.reflections f ON f.record_id = r.id
      LEFT JOIN butler_intel.phase_reviews p ON p.record_id = r.id;

DO $$
BEGIN
    GRANT SELECT ON butler_intel.knowledge_versions, butler_intel.knowledge, butler_intel.memory_hierarchy
        TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
