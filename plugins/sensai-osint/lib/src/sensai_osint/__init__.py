"""sensai-osint: governed, compounding OSINT investigations of named entities.

Every step runs inside a case (purpose, lawful basis, scope), passes the ethics policy, runs one tool in a macOS
sandbox, and adds typed entities, observations and edges with provenance to a PostgreSQL entity graph. Each new
entity makes further steps possible, so information compounds; the ethics hook pauses grey-area steps for a
person's decision and hard limits are never crossed.
"""

__version__ = "0.1.0"
