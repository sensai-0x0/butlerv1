-- Engineering Memory Phase 3: one core record per memory (UUID), a detail table per memory type, and
-- typed links between records (.agents/memory/butlers-memory.md, .agents/memory/BUTLERS_MEMORY.md).
-- Data moves forward in this one transaction; the old table names become read-only views.

-- 1. Core record: the five dimensions every memory has.
CREATE TABLE butler_intel.memory_records (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ref           text NOT NULL UNIQUE CHECK (length(ref) BETWEEN 1 AND 100),
    memory_type   text NOT NULL CHECK (memory_type IN
                      ('episodic', 'semantic', 'procedural', 'normative', 'hypothesis', 'task_state')),
    memory_scope  text NOT NULL CHECK (memory_scope IN ('engineering_session', 'engineering_shared')),
    authority     text NOT NULL CHECK (authority IN
                      ('observed', 'derived', 'provisional', 'verified', 'approved', 'rejected', 'superseded',
                       'retired')),
    lifecycle     text NOT NULL CHECK (lifecycle IN
                      ('retained_30_days', 'until_decided', 'until_superseded', 'permanent')),
    created_at    timestamptz NOT NULL,
    seq           bigint GENERATED ALWAYS AS IDENTITY,
    UNIQUE (id, ref, memory_type)
);
CREATE INDEX memory_records_type_idx ON butler_intel.memory_records (memory_type, created_at);

-- Only the authority of a record may change; only observed episodes and task state may be deleted (retention).
CREATE FUNCTION butler_intel.guard_memory_record() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.memory_type IN ('episodic', 'task_state') AND OLD.authority = 'observed' THEN
            RETURN OLD;
        END IF;
        RAISE EXCEPTION 'memory record % (%, %) is kept; only observed episodes and task state expire',
            OLD.ref, OLD.memory_type, OLD.authority USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF (NEW.id, NEW.ref, NEW.memory_type, NEW.memory_scope, NEW.lifecycle, NEW.created_at)
       IS DISTINCT FROM (OLD.id, OLD.ref, OLD.memory_type, OLD.memory_scope, OLD.lifecycle, OLD.created_at) THEN
        RAISE EXCEPTION 'memory record % is immutable except for its authority', OLD.ref
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER memory_records_guard BEFORE UPDATE OR DELETE ON butler_intel.memory_records
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_memory_record();

-- 2. Episodic detail: events (formerly `experiences`).
CREATE TABLE butler_intel.episodes (
    record_id     uuid PRIMARY KEY,
    id            text NOT NULL UNIQUE,
    session_id    text NOT NULL CHECK (length(session_id) BETWEEN 1 AND 200),
    kind          text NOT NULL CHECK (kind IN (
                      'session_start', 'prompt', 'tool_use', 'tool_failure', 'guard_denial', 'test_result',
                      'git_event', 'subagent_stop', 'compact', 'stop', 'session_end', 'decision')),
    summary       text NOT NULL CHECK (length(summary) <= 280),
    source        text NOT NULL,
    attributes    jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(attributes) = 'object'),
    occurred_at   timestamptz NOT NULL,
    memory_type   text NOT NULL DEFAULT 'episodic' CHECK (memory_type = 'episodic'),
    memory_scope  text NOT NULL DEFAULT 'engineering_session' CHECK (memory_scope = 'engineering_session'),
    seq           bigint GENERATED ALWAYS AS IDENTITY,
    FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type)
        ON DELETE CASCADE
);
CREATE INDEX episodes_session_idx ON butler_intel.episodes (session_id, occurred_at, seq);
CREATE INDEX episodes_occurred_idx ON butler_intel.episodes (occurred_at);

-- 3. Hypothesis detail (formerly `candidates`). Phase 4 extends its lifecycle.
CREATE TABLE butler_intel.hypotheses (
    record_id       uuid PRIMARY KEY,
    id              text NOT NULL UNIQUE,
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
    memory_scope    text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared'),
    FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type)
);
CREATE INDEX hypotheses_status_idx ON butler_intel.hypotheses (status, created_at);
CREATE INDEX hypotheses_pending_key_idx ON butler_intel.hypotheses (key) WHERE status = 'pending';

-- 4. Durable knowledge, one table per type. A key belongs to exactly one type for all its versions.
CREATE TABLE butler_intel.knowledge_keys (
    key          text PRIMARY KEY CHECK (key ~ '^[a-z0-9][a-z0-9./-]{2,79}$'),
    memory_type  text NOT NULL CHECK (memory_type IN ('semantic', 'procedural', 'normative')),
    UNIQUE (key, memory_type)
);

CREATE TABLE butler_intel.semantic_facts (
    record_id      uuid PRIMARY KEY,
    id             text NOT NULL UNIQUE,
    key            text NOT NULL,
    version        integer NOT NULL CHECK (version >= 1),
    kind           text NOT NULL CHECK (kind IN ('pitfall', 'regression')),
    title          text NOT NULL,
    body           text NOT NULL,
    scope          text[] NOT NULL DEFAULT '{}',
    confidence     double precision NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    evidence       jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'array'),
    provenance     jsonb NOT NULL CHECK (provenance ?& ARRAY['proposed_by', 'approved_by', 'source_session',
                                                             'candidate_id', 'content_hash']),
    status         text NOT NULL CHECK (status IN ('active', 'superseded', 'retired')),
    supersedes     text REFERENCES butler_intel.semantic_facts (id),
    superseded_by  text REFERENCES butler_intel.semantic_facts (id) DEFERRABLE INITIALLY DEFERRED,
    created_at     timestamptz NOT NULL,
    memory_type    text NOT NULL DEFAULT 'semantic' CHECK (memory_type = 'semantic'),
    memory_scope   text NOT NULL DEFAULT 'engineering_shared' CHECK (memory_scope = 'engineering_shared'),
    search         tsvector GENERATED ALWAYS AS (butler_intel.search_vector(title, body, scope)) STORED,
    UNIQUE (key, version),
    CHECK ((status = 'superseded') = (superseded_by IS NOT NULL)),
    FOREIGN KEY (key, memory_type) REFERENCES butler_intel.knowledge_keys (key, memory_type),
    FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type)
);

CREATE TABLE butler_intel.procedures (LIKE butler_intel.semantic_facts INCLUDING DEFAULTS INCLUDING GENERATED);
ALTER TABLE butler_intel.procedures
    ALTER COLUMN memory_type SET DEFAULT 'procedural',
    ADD PRIMARY KEY (record_id),
    ADD UNIQUE (id),
    ADD UNIQUE (key, version),
    ADD CHECK (version >= 1),
    ADD CHECK (kind IN ('pattern', 'runbook')),
    ADD CHECK (confidence BETWEEN 0 AND 1),
    ADD CHECK (jsonb_typeof(evidence) = 'array'),
    ADD CHECK (provenance ?& ARRAY['proposed_by', 'approved_by', 'source_session', 'candidate_id', 'content_hash']),
    ADD CHECK (status IN ('active', 'superseded', 'retired')),
    ADD CHECK ((status = 'superseded') = (superseded_by IS NOT NULL)),
    ADD CHECK (memory_type = 'procedural'),
    ADD CHECK (memory_scope = 'engineering_shared'),
    ADD FOREIGN KEY (supersedes) REFERENCES butler_intel.procedures (id),
    ADD FOREIGN KEY (superseded_by) REFERENCES butler_intel.procedures (id) DEFERRABLE INITIALLY DEFERRED,
    ADD FOREIGN KEY (key, memory_type) REFERENCES butler_intel.knowledge_keys (key, memory_type),
    ADD FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type);

CREATE TABLE butler_intel.norms (LIKE butler_intel.semantic_facts INCLUDING DEFAULTS INCLUDING GENERATED);
ALTER TABLE butler_intel.norms
    ALTER COLUMN memory_type SET DEFAULT 'normative',
    ADD PRIMARY KEY (record_id),
    ADD UNIQUE (id),
    ADD UNIQUE (key, version),
    ADD CHECK (version >= 1),
    ADD CHECK (kind IN ('rule', 'decision')),
    ADD CHECK (confidence BETWEEN 0 AND 1),
    ADD CHECK (jsonb_typeof(evidence) = 'array'),
    ADD CHECK (provenance ?& ARRAY['proposed_by', 'approved_by', 'source_session', 'candidate_id', 'content_hash']),
    ADD CHECK (status IN ('active', 'superseded', 'retired')),
    ADD CHECK ((status = 'superseded') = (superseded_by IS NOT NULL)),
    ADD CHECK (memory_type = 'normative'),
    ADD CHECK (memory_scope = 'engineering_shared'),
    ADD FOREIGN KEY (supersedes) REFERENCES butler_intel.norms (id),
    ADD FOREIGN KEY (superseded_by) REFERENCES butler_intel.norms (id) DEFERRABLE INITIALLY DEFERRED,
    ADD FOREIGN KEY (key, memory_type) REFERENCES butler_intel.knowledge_keys (key, memory_type),
    ADD FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type);

-- Shared indexes for the three knowledge tables.
CREATE UNIQUE INDEX semantic_facts_one_active_idx ON butler_intel.semantic_facts (key) WHERE status = 'active';
CREATE UNIQUE INDEX procedures_one_active_idx ON butler_intel.procedures (key) WHERE status = 'active';
CREATE UNIQUE INDEX norms_one_active_idx ON butler_intel.norms (key) WHERE status = 'active';
CREATE INDEX semantic_facts_search_idx ON butler_intel.semantic_facts USING gin (search);
CREATE INDEX procedures_search_idx ON butler_intel.procedures USING gin (search);
CREATE INDEX norms_search_idx ON butler_intel.norms USING gin (search);

-- 5. Typed links between records.
CREATE FUNCTION butler_intel.link_pair_allowed(relation text, source_type text, target_type text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE relation
        WHEN 'evidence_for' THEN source_type IN ('episodic', 'semantic', 'procedural', 'normative')
                             AND target_type IN ('hypothesis', 'semantic', 'procedural', 'normative')
        WHEN 'evidence_against' THEN source_type IN ('episodic', 'semantic', 'procedural', 'normative')
                             AND target_type IN ('hypothesis', 'semantic', 'procedural', 'normative')
        WHEN 'derived_from' THEN source_type IN ('hypothesis', 'semantic', 'procedural', 'normative')
                             AND target_type IN ('episodic', 'semantic', 'hypothesis')
        WHEN 'promoted_to' THEN source_type = 'hypothesis' AND target_type IN ('semantic', 'procedural', 'normative')
        WHEN 'supersedes' THEN source_type = target_type
                             AND source_type IN ('hypothesis', 'semantic', 'procedural', 'normative')
        WHEN 'depends_on' THEN source_type IN ('procedural', 'task_state')
                             AND target_type IN ('semantic', 'procedural', 'normative', 'task_state')
        WHEN 'produced' THEN source_type = 'task_state' AND target_type = 'episodic'
        ELSE false
    END
$$;

CREATE TABLE butler_intel.memory_links (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id   uuid NOT NULL REFERENCES butler_intel.memory_records (id) ON DELETE CASCADE,
    target_id   uuid NOT NULL REFERENCES butler_intel.memory_records (id) ON DELETE CASCADE,
    relation    text NOT NULL CHECK (relation IN ('evidence_for', 'evidence_against', 'derived_from', 'promoted_to',
                                                  'supersedes', 'depends_on', 'produced')),
    note        text NOT NULL DEFAULT '' CHECK (length(note) <= 200),
    created_at  timestamptz NOT NULL DEFAULT now(),
    CHECK (source_id <> target_id),
    UNIQUE (source_id, target_id, relation)
);
CREATE INDEX memory_links_target_idx ON butler_intel.memory_links (target_id, relation);

CREATE FUNCTION butler_intel.guard_memory_link() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, butler_intel AS $$
DECLARE
    s text;
    t text;
BEGIN
    SELECT memory_type INTO s FROM butler_intel.memory_records WHERE id = NEW.source_id;
    SELECT memory_type INTO t FROM butler_intel.memory_records WHERE id = NEW.target_id;
    IF NOT butler_intel.link_pair_allowed(NEW.relation, s, t) THEN
        RAISE EXCEPTION 'a % link cannot join % to %', NEW.relation, s, t USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER memory_links_pair BEFORE INSERT ON butler_intel.memory_links
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_memory_link();
CREATE TRIGGER memory_links_append_only BEFORE UPDATE ON butler_intel.memory_links
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();

-- 6. Status changes keep the core record's authority in step, whoever makes them.
CREATE FUNCTION butler_intel.sync_authority() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, butler_intel AS $$
BEGIN
    UPDATE butler_intel.memory_records
       SET authority = CASE NEW.status
                           WHEN 'pending' THEN 'provisional'
                           WHEN 'approved' THEN 'approved'
                           WHEN 'rejected' THEN 'rejected'
                           WHEN 'active' THEN 'approved'
                           WHEN 'superseded' THEN 'superseded'
                           WHEN 'retired' THEN 'retired'
                           ELSE authority
                       END
     WHERE id = NEW.record_id;
    RETURN NEW;
END $$;

-- 7. Move the data. Every row gets a UUID record; nothing is dropped before it has been copied.
INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle, created_at)
SELECT id, 'episodic', 'engineering_session', 'observed', 'retained_30_days', occurred_at
  FROM butler_intel.experiences ORDER BY seq;
INSERT INTO butler_intel.episodes (record_id, id, session_id, kind, summary, source, attributes, occurred_at)
SELECT r.id, e.id, e.session_id, e.kind, e.summary, e.source, e.attributes, e.occurred_at
  FROM butler_intel.experiences e JOIN butler_intel.memory_records r ON r.ref = e.id ORDER BY e.seq;

INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle, created_at)
SELECT id, 'hypothesis', 'engineering_shared',
       CASE status WHEN 'pending' THEN 'provisional' WHEN 'approved' THEN 'approved' ELSE 'rejected' END,
       CASE status WHEN 'pending' THEN 'until_decided' ELSE 'permanent' END, created_at
  FROM butler_intel.candidates;
INSERT INTO butler_intel.hypotheses (record_id, id, key, kind, title, body, scope, confidence, evidence,
                                     proposed_by, source_session, supersedes_key, status, created_at)
SELECT r.id, c.id, c.key, c.kind, c.title, c.body, c.scope, c.confidence, c.evidence, c.proposed_by,
       c.source_session, c.supersedes_key, c.status, c.created_at
  FROM butler_intel.candidates c JOIN butler_intel.memory_records r ON r.ref = c.id;

INSERT INTO butler_intel.knowledge_keys (key, memory_type)
SELECT DISTINCT key, memory_type FROM butler_intel.knowledge;
INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle, created_at)
SELECT id, memory_type, 'engineering_shared',
       CASE status WHEN 'active' THEN 'approved' WHEN 'superseded' THEN 'superseded' ELSE 'retired' END,
       'until_superseded', created_at
  FROM butler_intel.knowledge;
INSERT INTO butler_intel.semantic_facts (record_id, id, key, version, kind, title, body, scope, confidence, evidence,
                                         provenance, status, supersedes, superseded_by, created_at)
SELECT r.id, k.id, k.key, k.version, k.kind, k.title, k.body, k.scope, k.confidence, k.evidence, k.provenance,
       k.status, k.supersedes, k.superseded_by, k.created_at
  FROM butler_intel.knowledge k JOIN butler_intel.memory_records r ON r.ref = k.id
 WHERE k.memory_type = 'semantic' ORDER BY k.key, k.version;
INSERT INTO butler_intel.procedures (record_id, id, key, version, kind, title, body, scope, confidence, evidence,
                                     provenance, status, supersedes, superseded_by, created_at)
SELECT r.id, k.id, k.key, k.version, k.kind, k.title, k.body, k.scope, k.confidence, k.evidence, k.provenance,
       k.status, k.supersedes, k.superseded_by, k.created_at
  FROM butler_intel.knowledge k JOIN butler_intel.memory_records r ON r.ref = k.id
 WHERE k.memory_type = 'procedural' ORDER BY k.key, k.version;
INSERT INTO butler_intel.norms (record_id, id, key, version, kind, title, body, scope, confidence, evidence,
                                provenance, status, supersedes, superseded_by, created_at)
SELECT r.id, k.id, k.key, k.version, k.kind, k.title, k.body, k.scope, k.confidence, k.evidence, k.provenance,
       k.status, k.supersedes, k.superseded_by, k.created_at
  FROM butler_intel.knowledge k JOIN butler_intel.memory_records r ON r.ref = k.id
 WHERE k.memory_type = 'normative' ORDER BY k.key, k.version;

-- Reflections and phase reviews keep their tables and gain a core record.
ALTER TABLE butler_intel.reflections ADD COLUMN record_id uuid,
    ADD COLUMN memory_type text NOT NULL DEFAULT 'episodic' CHECK (memory_type = 'episodic');
INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle, created_at)
SELECT id, 'episodic', 'engineering_session', 'derived', 'permanent', created_at FROM butler_intel.reflections;
UPDATE butler_intel.reflections f SET record_id = r.id FROM butler_intel.memory_records r WHERE r.ref = f.id;
ALTER TABLE butler_intel.reflections ALTER COLUMN record_id SET NOT NULL,
    ADD UNIQUE (record_id),
    ADD FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type);

ALTER TABLE butler_intel.phase_reviews ADD COLUMN record_id uuid;
INSERT INTO butler_intel.memory_records (ref, memory_type, memory_scope, authority, lifecycle, created_at)
SELECT id, 'semantic', 'engineering_shared', 'derived', 'permanent', created_at FROM butler_intel.phase_reviews;
ALTER TABLE butler_intel.phase_reviews DISABLE TRIGGER phase_reviews_append_only;
UPDATE butler_intel.phase_reviews p SET record_id = r.id FROM butler_intel.memory_records r WHERE r.ref = p.id;
ALTER TABLE butler_intel.phase_reviews ENABLE TRIGGER phase_reviews_append_only;
ALTER TABLE butler_intel.phase_reviews ALTER COLUMN record_id SET NOT NULL,
    ADD UNIQUE (record_id),
    ADD FOREIGN KEY (record_id, id, memory_type) REFERENCES butler_intel.memory_records (id, ref, memory_type);

-- 8. Links recovered from what the old rows already recorded.
CREATE VIEW butler_intel.knowledge_versions AS
    SELECT * FROM butler_intel.semantic_facts
    UNION ALL SELECT * FROM butler_intel.procedures
    UNION ALL SELECT * FROM butler_intel.norms;

INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT src.id, h.record_id, 'evidence_for', h.created_at
  FROM butler_intel.hypotheses h CROSS JOIN LATERAL jsonb_array_elements(h.evidence) ev
  JOIN butler_intel.memory_records src ON src.ref = ev->>'ref' AND src.memory_type = 'episodic'
 WHERE ev->>'kind' = 'experience'
ON CONFLICT DO NOTHING;
INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT src.id, k.record_id, 'evidence_for', k.created_at
  FROM butler_intel.knowledge_versions k CROSS JOIN LATERAL jsonb_array_elements(k.evidence) ev
  JOIN butler_intel.memory_records src ON src.ref = ev->>'ref' AND src.memory_type = 'episodic'
 WHERE ev->>'kind' = 'experience'
ON CONFLICT DO NOTHING;
INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT h.record_id, k.record_id, 'promoted_to', k.created_at
  FROM butler_intel.knowledge_versions k JOIN butler_intel.hypotheses h ON h.id = k.provenance->>'candidate_id'
ON CONFLICT DO NOTHING;
INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT k.record_id, old.record_id, 'supersedes', k.created_at
  FROM butler_intel.knowledge_versions k JOIN butler_intel.knowledge_versions old ON old.id = k.supersedes
ON CONFLICT DO NOTHING;
INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT h.record_id, f.record_id, 'derived_from', f.created_at
  FROM butler_intel.reflections f CROSS JOIN LATERAL jsonb_array_elements_text(f.payload->'candidate_ids') cid
  JOIN butler_intel.hypotheses h ON h.id = cid
ON CONFLICT DO NOTHING;
INSERT INTO butler_intel.memory_links (source_id, target_id, relation, created_at)
SELECT h.record_id, p.record_id, 'derived_from', p.created_at
  FROM butler_intel.phase_reviews p CROSS JOIN LATERAL unnest(p.candidate_ids) cid
  JOIN butler_intel.hypotheses h ON h.id = cid
ON CONFLICT DO NOTHING;

-- 9. Approvals now reference hypotheses; then the old tables go and their names become read-only views.
ALTER TABLE butler_intel.approvals DROP CONSTRAINT approvals_candidate_id_fkey,
    ADD CONSTRAINT approvals_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES butler_intel.hypotheses (id);

DROP VIEW butler_intel.memory_hierarchy;
DROP TABLE butler_intel.knowledge;
DROP TABLE butler_intel.candidates;
DROP TABLE butler_intel.experiences;

CREATE VIEW butler_intel.experiences AS
    SELECT id, session_id, kind, summary, source, attributes, occurred_at, memory_type, memory_scope, seq
      FROM butler_intel.episodes;
CREATE VIEW butler_intel.candidates AS
    SELECT id, key, kind, title, body, scope, confidence, evidence, proposed_by, source_session, supersedes_key,
           status, created_at, memory_type, memory_scope
      FROM butler_intel.hypotheses;
CREATE VIEW butler_intel.knowledge AS SELECT * FROM butler_intel.knowledge_versions;

CREATE FUNCTION butler_intel.refuse_view_write() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    RAISE EXCEPTION '%.% is a read-only compatibility view; write through butler-intel', TG_TABLE_SCHEMA, TG_TABLE_NAME
        USING ERRCODE = 'insufficient_privilege';
END $$;
CREATE TRIGGER experiences_read_only INSTEAD OF INSERT OR UPDATE OR DELETE ON butler_intel.experiences
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_view_write();
CREATE TRIGGER candidates_read_only INSTEAD OF INSERT OR UPDATE OR DELETE ON butler_intel.candidates
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_view_write();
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
           coalesce(e.kind, h.kind, k.kind, CASE WHEN f.id IS NOT NULL THEN 'reflection' ELSE 'phase_review' END)
               AS label,
           coalesce(h.status, k.status) AS status, r.created_at AS at
      FROM butler_intel.memory_records r
      LEFT JOIN butler_intel.episodes e ON e.record_id = r.id
      LEFT JOIN butler_intel.hypotheses h ON h.record_id = r.id
      LEFT JOIN butler_intel.knowledge_versions k ON k.record_id = r.id
      LEFT JOIN butler_intel.reflections f ON f.record_id = r.id
      LEFT JOIN butler_intel.phase_reviews p ON p.record_id = r.id;

-- 10. The governance guards and audit move with the data.
CREATE TRIGGER hypotheses_guard_update BEFORE UPDATE ON butler_intel.hypotheses
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_candidate_update();
CREATE TRIGGER hypotheses_no_delete BEFORE DELETE ON butler_intel.hypotheses
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER hypotheses_audit AFTER INSERT OR UPDATE OF status ON butler_intel.hypotheses
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER hypotheses_sync_authority AFTER UPDATE OF status ON butler_intel.hypotheses
    FOR EACH ROW EXECUTE FUNCTION butler_intel.sync_authority();

CREATE TRIGGER semantic_facts_guard_update BEFORE UPDATE ON butler_intel.semantic_facts
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_knowledge_update();
CREATE TRIGGER semantic_facts_no_delete BEFORE DELETE ON butler_intel.semantic_facts
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER semantic_facts_audit AFTER INSERT OR UPDATE OF status ON butler_intel.semantic_facts
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER semantic_facts_sync_authority AFTER UPDATE OF status ON butler_intel.semantic_facts
    FOR EACH ROW EXECUTE FUNCTION butler_intel.sync_authority();

CREATE TRIGGER procedures_guard_update BEFORE UPDATE ON butler_intel.procedures
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_knowledge_update();
CREATE TRIGGER procedures_no_delete BEFORE DELETE ON butler_intel.procedures
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER procedures_audit AFTER INSERT OR UPDATE OF status ON butler_intel.procedures
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER procedures_sync_authority AFTER UPDATE OF status ON butler_intel.procedures
    FOR EACH ROW EXECUTE FUNCTION butler_intel.sync_authority();

CREATE TRIGGER norms_guard_update BEFORE UPDATE ON butler_intel.norms
    FOR EACH ROW EXECUTE FUNCTION butler_intel.guard_knowledge_update();
CREATE TRIGGER norms_no_delete BEFORE DELETE ON butler_intel.norms
    FOR EACH ROW EXECUTE FUNCTION butler_intel.refuse_change();
CREATE TRIGGER norms_audit AFTER INSERT OR UPDATE OF status ON butler_intel.norms
    FOR EACH ROW EXECUTE FUNCTION butler_intel.audit_change();
CREATE TRIGGER norms_sync_authority AFTER UPDATE OF status ON butler_intel.norms
    FOR EACH ROW EXECUTE FUNCTION butler_intel.sync_authority();

-- 11. Grants for the agent / reviewer roles (see 0002).
DO $$
BEGIN
    REVOKE ALL ON butler_intel.memory_records, butler_intel.episodes, butler_intel.hypotheses,
                  butler_intel.knowledge_keys, butler_intel.semantic_facts, butler_intel.procedures,
                  butler_intel.norms, butler_intel.memory_links FROM PUBLIC;
    GRANT SELECT, INSERT, DELETE ON butler_intel.memory_records TO butler_intel_agent;
    GRANT SELECT, INSERT ON butler_intel.episodes, butler_intel.hypotheses, butler_intel.memory_links
        TO butler_intel_agent;
    GRANT SELECT ON butler_intel.knowledge_keys, butler_intel.semantic_facts, butler_intel.procedures,
                    butler_intel.norms, butler_intel.knowledge_versions, butler_intel.knowledge,
                    butler_intel.experiences, butler_intel.candidates, butler_intel.memory_hierarchy
        TO butler_intel_agent;
    GRANT UPDATE (status) ON butler_intel.hypotheses TO butler_intel_reviewer;
    GRANT INSERT ON butler_intel.knowledge_keys TO butler_intel_reviewer;
    GRANT INSERT, UPDATE (status, superseded_by) ON butler_intel.semantic_facts, butler_intel.procedures,
                                                    butler_intel.norms TO butler_intel_reviewer;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
