-- Engineering Memory Phase 4: hypotheses get a full lifecycle (butlers-memory.md, type 5).
-- Stored names predate it: 'pending' means open and 'approved' means promoted.

ALTER TABLE butler_intel.hypotheses
    DROP CONSTRAINT hypotheses_status_check,
    ADD CONSTRAINT hypotheses_status_check CHECK (status IN
        ('pending', 'investigating', 'supported', 'refuted', 'approved', 'rejected')),
    ADD COLUMN verification_method text NOT NULL DEFAULT '' CHECK (length(verification_method) <= 500);

DROP INDEX butler_intel.hypotheses_pending_key_idx;
CREATE INDEX hypotheses_undecided_key_idx ON butler_intel.hypotheses (key)
    WHERE status IN ('pending', 'investigating', 'supported', 'refuted');

-- Must match domain/hypothesis.py TRANSITIONS exactly (a test compares every pair).
CREATE FUNCTION butler_intel.hypothesis_transition_allowed(from_status text, to_status text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE from_status
        WHEN 'pending' THEN to_status IN ('investigating', 'approved', 'rejected')
        WHEN 'investigating' THEN to_status IN ('supported', 'refuted', 'approved', 'rejected')
        WHEN 'supported' THEN to_status IN ('investigating', 'approved', 'rejected')
        WHEN 'refuted' THEN to_status IN ('investigating', 'rejected')
        ELSE false
    END
$$;

-- Content stays immutable; the status moves only along the lifecycle; only reviewers decide.
CREATE OR REPLACE FUNCTION butler_intel.guard_candidate_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF (NEW.id, NEW.key, NEW.kind, NEW.title, NEW.body, NEW.scope, NEW.confidence, NEW.evidence, NEW.proposed_by,
        NEW.source_session, NEW.supersedes_key, NEW.created_at)
       IS DISTINCT FROM
       (OLD.id, OLD.key, OLD.kind, OLD.title, OLD.body, OLD.scope, OLD.confidence, OLD.evidence, OLD.proposed_by,
        OLD.source_session, OLD.supersedes_key, OLD.created_at) THEN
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

-- The lifecycle's history: status moves, results and evidence, append-only.
CREATE TABLE butler_intel.hypothesis_notes (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    hypothesis_id  text NOT NULL REFERENCES butler_intel.hypotheses (id),
    kind           text NOT NULL CHECK (kind IN ('status', 'result', 'evidence')),
    text           text NOT NULL CHECK (length(btrim(text)) > 0 AND length(text) <= 500),
    recorded_by    text NOT NULL CHECK (length(btrim(recorded_by)) > 0),
    status_from    text CHECK (status_from IN ('pending', 'investigating', 'supported', 'refuted', 'approved',
                                               'rejected')),
    status_to      text CHECK (status_to IN ('pending', 'investigating', 'supported', 'refuted', 'approved',
                                             'rejected')),
    recorded_at    timestamptz NOT NULL,
    seq            bigint GENERATED ALWAYS AS IDENTITY,
    CHECK ((kind = 'status') = (status_to IS NOT NULL))
);
CREATE INDEX hypothesis_notes_hypothesis_idx ON butler_intel.hypothesis_notes (hypothesis_id, recorded_at, seq);
CREATE TRIGGER hypothesis_notes_append_only BEFORE UPDATE OR DELETE ON butler_intel.hypothesis_notes
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();

DO $$
BEGIN
    REVOKE ALL ON butler_intel.hypothesis_notes FROM PUBLIC;
    GRANT SELECT, INSERT ON butler_intel.hypothesis_notes TO butler_intel_agent;
    GRANT UPDATE (status, verification_method) ON butler_intel.hypotheses TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
