"""The current schema. Code imports from here; migrations import their frozen schema_vN module."""

from butler_supervisor.processlog import catalog_v1 as catalog
from butler_supervisor.storage import schema_v4 as current

CATALOG = catalog
REVISION = current.REVISION
METADATA = current.metadata()
TABLES = METADATA.tables
