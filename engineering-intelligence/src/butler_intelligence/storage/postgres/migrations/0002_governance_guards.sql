-- Governance enforced by the database, so a bug or a hand-written query cannot bypass it.

-- Knowledge content is immutable once written; only status and the supersession link may change,
-- and only forward (active -> superseded | retired). History is never deleted.
CREATE FUNCTION butler_intel.guard_knowledge_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF (NEW.id, NEW.key, NEW.version, NEW.kind, NEW.title, NEW.body, NEW.scope, NEW.confidence, NEW.evidence,
        NEW.provenance, NEW.supersedes, NEW.created_at, NEW.memory_type, NEW.memory_scope)
       IS DISTINCT FROM
       (OLD.id, OLD.key, OLD.version, OLD.kind, OLD.title, OLD.body, OLD.scope, OLD.confidence, OLD.evidence,
        OLD.provenance, OLD.supersedes, OLD.created_at, OLD.memory_type, OLD.memory_scope) THEN
        RAISE EXCEPTION 'knowledge % is immutable; propose a superseding version instead', OLD.id
            USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status <> 'active' AND NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'knowledge % is % and cannot change status', OLD.id, OLD.status
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER knowledge_guard_update BEFORE UPDATE ON butler_intel.knowledge
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_knowledge_update();

-- Candidates move pending -> approved | rejected exactly once; their content never changes.
CREATE FUNCTION butler_intel.guard_candidate_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF (NEW.id, NEW.key, NEW.kind, NEW.title, NEW.body, NEW.scope, NEW.confidence, NEW.evidence, NEW.proposed_by,
        NEW.source_session, NEW.supersedes_key, NEW.created_at)
       IS DISTINCT FROM
       (OLD.id, OLD.key, OLD.kind, OLD.title, OLD.body, OLD.scope, OLD.confidence, OLD.evidence, OLD.proposed_by,
        OLD.source_session, OLD.supersedes_key, OLD.created_at) THEN
        RAISE EXCEPTION 'candidate % content is immutable', OLD.id USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status <> 'pending' AND NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'candidate % was already %', OLD.id, OLD.status USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER candidates_guard_update BEFORE UPDATE ON butler_intel.candidates
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_candidate_update();

CREATE FUNCTION butler_intel.refuse_change() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    RAISE EXCEPTION '% on %.% is not allowed: governed memory is append-only', TG_OP, TG_TABLE_SCHEMA, TG_TABLE_NAME
        USING ERRCODE = 'insufficient_privilege';
END $$;

CREATE TRIGGER knowledge_no_delete BEFORE DELETE ON butler_intel.knowledge
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER candidates_no_delete BEFORE DELETE ON butler_intel.candidates
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER approvals_append_only BEFORE UPDATE OR DELETE ON butler_intel.approvals
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER audit_append_only BEFORE UPDATE OR DELETE ON butler_intel.audit_events
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();

-- Every governed change leaves an audit row. SECURITY DEFINER so agents need no grant on audit_events.
CREATE FUNCTION butler_intel.audit_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    -- Shape, not content: identifiers and state only, never titles, bodies or evidence.
    INSERT INTO butler_intel.audit_events (entity, entity_id, action, detail)
    SELECT TG_TABLE_NAME, NEW.id, lower(TG_OP), coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
      FROM jsonb_each(to_jsonb(NEW)) AS f
     WHERE f.key IN ('key', 'version', 'status', 'candidate_id', 'verdict', 'reviewer', 'superseded_by');
    RETURN NEW;
END $$;

CREATE TRIGGER candidates_audit AFTER INSERT OR UPDATE OF status ON butler_intel.candidates
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER approvals_audit AFTER INSERT ON butler_intel.approvals
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER knowledge_audit AFTER INSERT OR UPDATE OF status ON butler_intel.knowledge
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();

-- Group roles (NOLOGIN). Deployments grant membership to login roles:
--   butler_intel_agent     capture, reflect, propose, read approved knowledge. Never approve.
--   butler_intel_reviewer  everything an agent can do, plus decide candidates and write knowledge.
-- A local superuser bypasses these; a shared server (or Supabase, later) must not hand agents one.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'butler_intel_agent') THEN
        CREATE ROLE butler_intel_agent NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'butler_intel_reviewer') THEN
        CREATE ROLE butler_intel_reviewer NOLOGIN;
    END IF;

    REVOKE ALL ON ALL TABLES IN SCHEMA butler_intel FROM PUBLIC;
    GRANT USAGE ON SCHEMA butler_intel TO butler_intel_agent, butler_intel_reviewer;

    GRANT SELECT, INSERT, DELETE ON butler_intel.experiences TO butler_intel_agent;
    GRANT SELECT, INSERT ON butler_intel.reflections, butler_intel.candidates, butler_intel.eval_reports
        TO butler_intel_agent;
    GRANT SELECT ON butler_intel.knowledge, butler_intel.memory_hierarchy, butler_intel.schema_migrations
        TO butler_intel_agent;

    GRANT butler_intel_agent TO butler_intel_reviewer;
    GRANT UPDATE (status) ON butler_intel.candidates TO butler_intel_reviewer;
    GRANT SELECT, INSERT ON butler_intel.approvals TO butler_intel_reviewer;
    GRANT INSERT, UPDATE (status, superseded_by) ON butler_intel.knowledge TO butler_intel_reviewer;
    GRANT SELECT ON butler_intel.audit_events TO butler_intel_reviewer;
EXCEPTION WHEN insufficient_privilege THEN
    -- Managed servers may not let the migrator create roles. Schema guards (triggers, checks) still
    -- apply; an operator runs this block as an admin (see operations/intelligence-postgres.md).
    RAISE WARNING 'butler_intel roles not created (insufficient privilege); run the grants as an admin';
END $$;
