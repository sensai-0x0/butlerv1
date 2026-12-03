-- Engineering Memory Phase 13: retire the read-only compatibility views that kept the pre-0004 names
-- (experiences, candidates, knowledge) readable. Nothing in butler_intelligence reads them; query the typed
-- tables (episodes, hypotheses, semantic_facts / procedures / norms), knowledge_versions or memory_hierarchy.

SET CONSTRAINTS ALL IMMEDIATE;

DROP VIEW butler_intel.knowledge;
DROP VIEW butler_intel.candidates;
DROP VIEW butler_intel.experiences;
