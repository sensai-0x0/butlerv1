-- Engineering Memory Phase 6: episodes as an OCEL 2.0 object-centric event log, as views (no copies).
-- Identifiers match domain/ocel.py: md5('kind:key')::uuid. A test compares these views with the Python
-- projection that `butler-intel export-ocel` writes.

CREATE FUNCTION butler_intel.ocel_uuid(kind text, key text) RETURNS uuid
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$ SELECT md5(kind || ':' || key)::uuid $$;

CREATE VIEW butler_intel.ocel_events AS
    SELECT butler_intel.ocel_uuid('event', e.id) AS ocel_id, e.kind, e.occurred_at AS ocel_time, e.source,
           coalesce(nullif(e.attributes->>'status', ''), nullif(e.attributes->>'action', ''), '') AS status
      FROM butler_intel.episodes e;

CREATE VIEW butler_intel.ocel_event_objects AS
    SELECT butler_intel.ocel_uuid('event', e.id) AS event_id, butler_intel.ocel_uuid('session', e.session_id) AS object_id,
           'session'::text AS object_kind, e.session_id AS object_key, 'in_session'::text AS qualifier
      FROM butler_intel.episodes e
    UNION ALL
    SELECT butler_intel.ocel_uuid('event', e.id), butler_intel.ocel_uuid(m.kind, e.attributes->>m.attribute), m.kind,
           e.attributes->>m.attribute, m.qualifier
      FROM butler_intel.episodes e
      CROSS JOIN (VALUES ('tool', 'tool', 'uses'), ('path', 'file', 'touches'), ('suite', 'suite', 'runs'),
                         ('task_id', 'task', 'updates'), ('decision_id', 'decision', 'decides'))
                 AS m (attribute, kind, qualifier)
     WHERE coalesce(e.attributes->>m.attribute, '') <> ''
    UNION ALL
    SELECT butler_intel.ocel_uuid('event', s.ref),
           butler_intel.ocel_uuid(CASE WHEN t.memory_type = 'hypothesis' THEN 'hypothesis' ELSE 'knowledge' END, t.ref),
           CASE WHEN t.memory_type = 'hypothesis' THEN 'hypothesis' ELSE 'knowledge' END, t.ref, l.relation
      FROM butler_intel.memory_links l
      JOIN butler_intel.memory_records s ON s.id = l.source_id
      JOIN butler_intel.memory_records t ON t.id = l.target_id
      JOIN butler_intel.episodes e ON e.record_id = s.id
     WHERE l.relation IN ('evidence_for', 'evidence_against')
       AND t.memory_type IN ('hypothesis', 'semantic', 'procedural', 'normative');

CREATE VIEW butler_intel.ocel_object_objects AS
    SELECT butler_intel.ocel_uuid('task', c.id) AS source_id, butler_intel.ocel_uuid('task', c.parent_id) AS target_id,
           'subtask_of'::text AS qualifier
      FROM butler_intel.tasks c WHERE c.parent_id IS NOT NULL
    UNION ALL
    SELECT butler_intel.ocel_uuid('hypothesis', s.ref), butler_intel.ocel_uuid('knowledge', t.ref), 'promoted_to'
      FROM butler_intel.memory_links l
      JOIN butler_intel.memory_records s ON s.id = l.source_id
      JOIN butler_intel.memory_records t ON t.id = l.target_id
     WHERE l.relation = 'promoted_to';

CREATE VIEW butler_intel.ocel_objects AS
    SELECT DISTINCT object_id AS ocel_id, object_kind, object_key FROM butler_intel.ocel_event_objects;

DO $$
BEGIN
    GRANT SELECT ON butler_intel.ocel_events, butler_intel.ocel_event_objects, butler_intel.ocel_object_objects,
                    butler_intel.ocel_objects TO butler_intel_agent;
EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'butler_intel roles missing or not grantable; run the grants as an admin';
END $$;
