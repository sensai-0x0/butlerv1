"""Known gaps after S9: guardrails are fixed at approval (ADR-0022). A later policy cannot move them."""

from __future__ import annotations

from dataclasses import replace
from pathlib import Path

import pytest
from sqlalchemy import exc, text

from butler_supervisor.application.governance import Governance
from butler_supervisor.application.policy import GuardrailSpec
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.storage import migrator
from butler_supervisor.storage.database import Store, make_engine
from test_governance import POLICY, PUBLIC, Clock, promotion, sign, waiting  # noqa: F401 - fixture

LOOSE = (GuardrailSpec("error_rate", "max_value", 1.0, 5),)


def test_the_monitor_reads_the_guardrails_fixed_at_approval(store: Store, waiting: ImprovementProposal) -> None:  # noqa: F811
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    fixed = POLICY.guardrails(waiting.approval_class)
    assert fixed and governance.guardrails_for(approval.approval_id, waiting.approval_class) == fixed
    # A later build ships a looser policy: the change approved under the old one keeps its guardrails.
    later = replace(POLICY, guardrails_by_class=POLICY.guardrails_by_class | {waiting.approval_class: LOOSE})
    assert Governance(store, later, PUBLIC, Clock()).guardrails_for(approval.approval_id,
                                                                   waiting.approval_class) == fixed
    # A decision recorded before guardrails were kept falls back to the policy.
    assert Governance(store, later, PUBLIC, Clock()).guardrails_for("apr-older", waiting.approval_class) == LOOSE
    with pytest.raises(exc.DatabaseError, match="append-only"), store.engine.begin() as connection:
        connection.execute(text("UPDATE approval_guardrails SET guardrails_json = '[]'"))


def test_only_approvals_fix_guardrails(store: Store, waiting: ImprovementProposal) -> None:  # noqa: F811
    governance = Governance(store, POLICY, PUBLIC, Clock())
    governance.record_approval(sign(waiting, "changes_requested"))
    with store.connect() as connection:
        assert connection.execute(text("SELECT count(*) FROM approval_guardrails")).scalar_one() == 0


def test_upgrade_from_0003_and_back(tmp_path: Path) -> None:
    engine = make_engine(tmp_path / "old.sqlite")
    migrator.upgrade(engine, "0003")
    migrator.upgrade(engine)
    assert migrator.current(engine) == "0004"
    migrator.downgrade(engine, "0003")
    with engine.connect() as connection:
        names = {r[0] for r in connection.execute(text("SELECT name FROM sqlite_master WHERE type = 'table'"))}
    assert "approval_guardrails" not in names
    migrator.upgrade(engine)
    assert migrator.current(engine) == "0004"
    engine.dispose()
