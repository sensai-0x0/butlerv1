"""Core memory records (migration 0004): every typed row is written together with its UUID record.

`with_record` builds one statement that inserts the core record and the typed row atomically. Table and
column names are module constants, never user input; every value is a bound parameter.
"""

from __future__ import annotations

from typing import Any

from ...domain.candidate import CandidateStatus
from ...domain.knowledge import KnowledgeKind, KnowledgeStatus
from ...domain.memory import Authority, Lifecycle, MemoryScope, MemoryType, memory_type_of

KNOWLEDGE_TABLES: dict[MemoryType, str] = {
    MemoryType.SEMANTIC: "butler_intel.semantic_facts",
    MemoryType.PROCEDURAL: "butler_intel.procedures",
    MemoryType.NORMATIVE: "butler_intel.norms",
}

_CANDIDATE_AUTHORITY = {
    CandidateStatus.PENDING: Authority.PROVISIONAL,
    CandidateStatus.INVESTIGATING: Authority.PROVISIONAL,
    CandidateStatus.SUPPORTED: Authority.PROVISIONAL,
    CandidateStatus.REFUTED: Authority.PROVISIONAL,
    CandidateStatus.APPROVED: Authority.APPROVED,
    CandidateStatus.REJECTED: Authority.REJECTED,
}
_KNOWLEDGE_AUTHORITY = {
    KnowledgeStatus.ACTIVE: Authority.APPROVED,
    KnowledgeStatus.SUPERSEDED: Authority.SUPERSEDED,
    KnowledgeStatus.RETIRED: Authority.RETIRED,
}


def knowledge_table(kind: KnowledgeKind) -> str:
    return KNOWLEDGE_TABLES[memory_type_of(kind)]


def candidate_authority(status: CandidateStatus) -> Authority:
    return _CANDIDATE_AUTHORITY[status]


def knowledge_authority(status: KnowledgeStatus) -> Authority:
    return _KNOWLEDGE_AUTHORITY[status]


def with_record(table: str, columns: tuple[str, ...], idempotent: bool = False) -> str:
    """INSERT the core record and `table`'s row in one statement. Params: the record fields plus `columns`.

    The typed row's `record_id` and `id` (its reference) come from the inserted record. When
    `idempotent`, an existing reference is skipped silently (rowcount 0) instead of raising.
    """
    conflict = " ON CONFLICT (ref) DO NOTHING" if idempotent else ""
    values = ", ".join(f"%({c})s" for c in columns)
    return (
        "WITH r AS (INSERT INTO butler_intel.memory_records"
        " (ref, memory_type, memory_scope, authority, lifecycle, created_at)"
        " VALUES (%(ref)s, %(memory_type)s, %(memory_scope)s, %(authority)s, %(lifecycle)s, %(record_created_at)s)"
        f"{conflict} RETURNING id, ref)"
        f" INSERT INTO {table} (record_id, id, {', '.join(columns)}) SELECT r.id, r.ref, {values} FROM r"
    )


def record_params(
    ref: str,
    memory_type: MemoryType,
    scope: MemoryScope,
    authority: Authority,
    lifecycle: Lifecycle,
    created_at: Any,
) -> dict[str, Any]:
    return {
        "ref": ref,
        "memory_type": memory_type.value,
        "memory_scope": scope.value,
        "authority": authority.value,
        "lifecycle": lifecycle.value,
        "record_created_at": created_at,
    }
