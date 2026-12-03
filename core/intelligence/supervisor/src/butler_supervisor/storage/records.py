"""Supervisory records: immutable revisions (reflections, findings, proposals, memory) and append-only facts
(evidence, experiments, approvals, deployments, bundles). Bodies are sealed; indexed columns are shape-only.

Every write appends an audit entry in the same transaction.
"""

from __future__ import annotations

import json
from collections.abc import Sequence
from typing import TypeVar

from pydantic import BaseModel
from sqlalchemy import Connection, Table, func, insert, select

from butler_supervisor.domain.amendments import MemoryAmendment
from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.primitives import ActorType, EvidenceRef, canonical_json, sha256_hex
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock, to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

M = TypeVar("M", bound=BaseModel)
VERSIONED: dict[type[BaseModel], tuple[str, str]] = {
    Reflection: ("reflections", "reflection_id"),
    Finding: ("findings", "finding_id"),
    ImprovementProposal: ("improvement_proposals", "proposal_id"),
    SupervisorMemoryRecord: ("supervisor_memory", "memory_id"),
    MemoryAmendment: ("memory_amendments", "amendment_id"),
}


def _columns(record: BaseModel) -> dict[str, object]:
    """Indexed, shape-only columns per record type."""
    match record:
        case Reflection():
            return {"scope": record.scope, "scope_id": record.scope_id, "status": record.status,
                    "generator_version": record.generator_version}
        case Finding():
            return {"category": record.category, "status": record.status,
                    "epistemic_status": record.epistemic_status.value, "signature": record.signature,
                    "confidence": record.confidence, "first_observed_at_us": to_us(record.first_observed_at),
                    "last_observed_at_us": to_us(record.last_observed_at)}
        case ImprovementProposal():
            return {"version": record.version, "proposal_type": record.proposal_type,
                    "approval_class": record.approval_class, "status": record.status,
                    "proposed_diff_hash": record.proposed_diff_hash,
                    "candidate_bundle_version": record.candidate_bundle_version}
        case SupervisorMemoryRecord():
            return {"memory_type": record.memory_type.value, "epistemic_status": record.epistemic_status.value,
                    "title": record.title, "summary": record.summary, "confidence": record.confidence,
                    "expires_at_us": to_us(record.expires_at) if record.expires_at else None,
                    "source_record_type": record.source_record.record_type,
                    "source_record_id": record.source_record.record_id,
                    "lifecycle": record.effective_lifecycle.value}
        case MemoryAmendment():
            return {"memory_id": record.memory_id, "base_revision": record.base_revision,
                    "status": record.status.value, "title": record.title, "summary": record.summary,
                    "confidence": record.confidence, "value_before": record.value_before,
                    "value_after": record.value_after}
    raise TypeError(f"not a versioned record: {type(record).__name__}")


class RecordStore:
    def __init__(self, store: Store, clock: Clock = system_clock, actor_id: str = "supervisor") -> None:
        self._store = store
        self._clock = clock
        self._audit = AuditLog(store, clock)
        self._actor = actor_id

    # --- versioned -------------------------------------------------------------------------------------------

    def save(self, record: BaseModel, correlation_id: str = "supervisor") -> int:
        """Append a new revision; returns its revision number (1 for a new record)."""
        table_name, key = VERSIONED[type(record)]
        table = TABLES[table_name]
        record_id = getattr(record, key)
        body = canonical_json(record.model_dump(mode="json")).encode("utf-8")
        with self._store.engine.begin() as connection:
            revision = 1 + (connection.execute(select(func.max(table.c.revision)).where(
                table.c[key] == record_id)).scalar() or 0)
            connection.execute(insert(table).values(
                **{key: record_id}, revision=revision, workspace_id=self._store.workspace_id,
                created_at_us=self._clock(), **_columns(record), record_hash=sha256_hex(body.decode("utf-8")),
                record_sealed=self._store.sealer.seal(body, f"{table_name}:{record_id}:{revision}")))
            self._link_evidence(connection, record, record_id, revision)
            self._audit.append(connection, actor_id=self._actor, actor_type=ActorType.SUPERVISOR,
                               action=f"{table_name}.revised" if revision > 1 else f"{table_name}.created",
                               target_type=table_name, target_id=f"{record_id}:r{revision}",
                               correlation_id=correlation_id, after_hash=sha256_hex(body.decode("utf-8")))
        return revision

    def latest(self, model: type[M], record_id: str) -> M | None:
        table_name, key = VERSIONED[model]
        table = TABLES[table_name]
        with self._store.engine.connect() as connection:
            row = connection.execute(select(table.c.revision, table.c.record_sealed).where(
                table.c[key] == record_id).order_by(table.c.revision.desc()).limit(1)).first()
        return None if row is None else self._open(model, table_name, record_id, row.revision, row.record_sealed)

    def history(self, model: type[M], record_id: str) -> list[M]:
        table_name, key = VERSIONED[model]
        table = TABLES[table_name]
        with self._store.engine.connect() as connection:
            rows = connection.execute(select(table.c.revision, table.c.record_sealed).where(
                table.c[key] == record_id).order_by(table.c.revision)).all()
        return [self._open(model, table_name, record_id, r.revision, r.record_sealed) for r in rows]

    def _open(self, model: type[M], table_name: str, record_id: str, revision: int, sealed: bytes) -> M:
        body = self._store.sealer.open(sealed, f"{table_name}:{record_id}:{revision}")
        return model.model_validate(json.loads(body))

    def _link_evidence(self, connection: Connection, record: BaseModel, record_id: str, revision: int) -> None:
        evidence: Sequence[EvidenceRef] = (getattr(record, "evidence", None)
                                           or getattr(record, "supporting_evidence", None) or ())
        self.add_evidence(connection, evidence)
        link = {Finding: ("finding_evidence", "finding_id"),
                ImprovementProposal: ("proposal_evidence", "proposal_id")}.get(type(record))
        if link:
            connection.execute(insert(TABLES[link[0]]).prefix_with("OR IGNORE"), [
                {link[1]: record_id, "revision": revision, "evidence_id": e.evidence_id} for e in evidence] or [])

    def add_evidence(self, connection: Connection, evidence: Sequence[EvidenceRef]) -> None:
        if not evidence:
            return
        connection.execute(insert(TABLES["evidence_records"]).prefix_with("OR IGNORE"), [
            {"evidence_id": e.evidence_id, "workspace_id": self._store.workspace_id, "source_type": e.source_type,
             "source_id": e.source_id, "source_version": e.source_version, "content_hash": e.content_hash,
             "locator": e.locator, "observed_at_us": to_us(e.observed_at), "sensitivity": e.sensitivity.value}
            for e in evidence])

    # --- append-only facts -----------------------------------------------------------------------------------

    def add_experiment(self, run: ExperimentRun) -> None:
        body = canonical_json(run.model_dump(mode="json")).encode("utf-8")
        with self._store.engine.begin() as connection:
            connection.execute(insert(TABLES["experiment_runs"]).values(
                experiment_id=run.experiment_id, workspace_id=self._store.workspace_id,
                proposal_id=run.proposal_id, proposal_version=run.proposal_version, diff_hash=run.diff_hash,
                result=run.result, started_at_us=to_us(run.started_at),
                completed_at_us=to_us(run.completed_at) if run.completed_at else None,
                record_hash=sha256_hex(body.decode("utf-8")),
                record_sealed=self._store.sealer.seal(body, f"experiment_runs:{run.experiment_id}")))
            metrics = [{"experiment_id": run.experiment_id, "arm": arm, "metric": name, "value": value}
                       for arm, values in (("baseline", run.baseline_metrics), ("candidate", run.candidate_metrics))
                       for name, value in values.items()]
            if metrics:
                connection.execute(insert(TABLES["experiment_metrics"]), metrics)
            self.add_evidence(connection, run.failure_examples)
            self._audit.append(connection, actor_id=self._actor, actor_type=ActorType.SUPERVISOR,
                               action="experiment.recorded", target_type="experiment", target_id=run.experiment_id,
                               correlation_id=run.proposal_id, outcome="success")

    def add_approval(self, approval: ApprovalDecision) -> None:
        """Butler.app's signed decision, recorded verbatim (signature verification arrives in S7)."""
        self._append_governance("approval_decisions", approval.approval_id, ActorType.PERSON, "person:local", {
            "approval_id": approval.approval_id, "proposal_id": approval.proposal_id,
            "proposal_version": approval.proposal_version, "approval_class": approval.approval_class,
            "diff_hash": approval.diff_hash, "decision": approval.decision,
            "decided_at_us": to_us(approval.decided_at), "expires_at_us": to_us(approval.expires_at),
            "signing_key_id": approval.signing_key_id,
            "record_json": canonical_json(approval.model_dump(mode="json"))}, approval.proposal_id)

    def add_deployment(self, record: DeploymentRecord) -> None:
        self._append_governance("deployment_records", record.deployment_id, ActorType.BUTLER_APP, "butler-app", {
            "deployment_id": record.deployment_id, "workspace_id": self._store.workspace_id,
            "proposal_id": record.proposal_id, "approval_id": record.approval_id, "action": record.action,
            "trigger": record.trigger, "previous_version": record.previous_version,
            "deployed_version": record.deployed_version, "rollback_target": record.rollback_target,
            "deployed_at_us": to_us(record.deployed_at), "health_status": record.health_status,
            "record_json": canonical_json(record.model_dump(mode="json"))}, record.proposal_id or record.deployment_id)

    def _append_governance(self, table_name: str, record_id: str, actor_type: ActorType, actor_id: str,
                           row: dict[str, object], correlation_id: str) -> None:
        with self._store.engine.begin() as connection:
            connection.execute(insert(TABLES[table_name]).values(**row))
            self._audit.append(connection, actor_id=actor_id, actor_type=actor_type, action=f"{table_name}.recorded",
                               target_type=table_name, target_id=record_id, correlation_id=correlation_id,
                               after_hash=sha256_hex(row["record_json"]))

    def add_bundle(self, bundle: BehaviourBundle, origin: str) -> str:
        version = bundle.version()
        with self._store.engine.begin() as connection:
            connection.execute(insert(TABLES["bundle_versions"]).prefix_with("OR IGNORE").values(
                bundle_version=version, parent_version=bundle.parent_version, origin=origin,
                created_at_us=self._clock(), canonical=bundle.canonical_bytes()))
        return version

    def count(self, table: str | Table) -> int:
        target = TABLES[table] if isinstance(table, str) else table
        with self._store.engine.connect() as connection:
            return connection.execute(select(func.count()).select_from(target)).scalar_one()
