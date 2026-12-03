-- Engineering Memory Phase 7: the normative register, a read-only mirror of ADRs and rule files.
-- The files stay the source of truth. Only `butler-intel normative sync` writes here: it sets the
-- transaction-local flag butler_intel.normative_sync = 'on'. Rows are never deleted; a vanished
-- file is marked 'removed'.

CREATE TABLE butler_intel.normative_sources (
    record_id     uuid PRIMARY KEY,
    id            text NOT NULL UNIQUE CHECK (id ~ '^(adr|rule):'),
    kind          text NOT NULL CHECK (kind IN ('adr', 'rule')),
    number        integer CHECK (number IS NULL OR number >= 1),
    title         text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
    path          text NOT NULL CHECK (path !~ '^/' AND path !~ '(^|/)\.\.(/|$)'),
    status        text NOT NULL CHECK (status IN
                      ('proposed', 'accepted', 'rejected', 'deprecated', 'superseded', 'in_force', 'removed')),
    scope         text[] NOT NULL DEFAULT '{}',
    decided_on    date,
    content_hash  text NOT NULL CHECK (content_hash ~ '^[0-9a-f]{64}$'),
    synced_at     timestamptz NOT NULL,
    memory_type   text NOT NULL DEFAULT 'normative' CHECK (memory_type = 'normative'),
    memory_scope  text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared'),
    CHECK ((kind = 'adr') = (number IS NOT NULL)),
    FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type)
);
CREATE INDEX normative_sources_kind_idx ON butler_intel.normative_sources (kind, status);

CREATE FUNCTION butler_intel.guard_normative_sources() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF TG_OP = 'DELETE' OR current_setting('butler_intel.normative_sync', true) IS DISTINCT FROM 'on' THEN
        RAISE EXCEPTION 'the normative register is a read-only mirror of the ADR and rule files; change the file'
            ' and run butler-intel normative sync' USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER normative_sources_read_only BEFORE INSERT OR UPDATE OR DELETE ON butler_intel.normative_sources
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_normative_sources();

DO $$
BEGIN
    REVOKE ALL ON butler_intel.normative_sources FROM PUBLIC;
    GRANT SELECT, INSERT, UPDATE ON butler_intel.normative_sources TO butler_intel_agent;
    GRANT UPDATE (authority) ON butler_intel.memory_records TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
