"""Process log: Butler's observed behaviour as an OCEL 2.0 object-centric event log (ocel-standard.org).

Every ingested SupervisorEvent is projected, in the same transaction, into OCEL 2.0 relational tables (prefixed
`ocel_` inside the sovereign store). `export.export_ocel` writes a standalone, spec-named OCEL 2.0 SQLite file that
pm4py, ProM, Celonis and other object-centric process-mining tools read directly.
"""
