"""Phase 8: retrieval respects authority (ADRs and rules first) and surfaces conflicts instead of hiding them."""

from __future__ import annotations

from pathlib import Path

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.conflicts import annotate
from butler_intelligence.application.flush_journal import export_snapshot
from butler_intelligence.application.investigate_hypothesis import add_evidence
from butler_intelligence.application.normative_sync import sync_normative
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.retrieve_context import context_for, context_from_snapshot
from butler_intelligence.application.supersede_knowledge import propose_supersession
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.domain.normative import NormKind, NormSource, NormStatus
from butler_intelligence.retrieval.context_builder import AUTHORITY_HEADER
from butler_intelligence.retrieval.lexical import query_terms
from butler_intelligence.retrieval.norm_ranking import rank_norms
from butler_intelligence.storage.snapshot import load_snapshot
from conftest import T0, make_candidate

ADR_PATH = "docs/engineering-intelligence/adr/0003-old-permissions.md"


def _norm(number: int | None, title: str, status: NormStatus, scope: tuple[str, ...] = (), kind=NormKind.ADR):
    path = f"docs/adr/{number}.md" if number else ".claude/rules/chrome.md"
    return NormSource(
        id=f"{kind.value}:{number or 'chrome'}",
        kind=kind,
        title=title,
        path=path,
        status=status,
        content_hash="0" * 64,
        number=number,
        scope=scope,
    )


def test_only_authoritative_norms_rank_and_rule_scopes_apply() -> None:
    norms = [
        _norm(11, "Chrome permissions allow-list", NormStatus.ACCEPTED),
        _norm(12, "Chrome permissions draft", NormStatus.PROPOSED),
        _norm(13, "Old chrome permissions", NormStatus.SUPERSEDED),
        _norm(None, "Chrome MV3 permissions", NormStatus.IN_FORCE, ("core/chrome/**",), NormKind.RULE),
    ]
    ids = [s.norm.id for s in rank_norms(norms, query_terms("chrome permissions"), path="core/chrome/src/a.ts")]
    assert set(ids) == {"adr:11", "rule:chrome"}
    macos = rank_norms(norms, query_terms("chrome permissions"), path="core/macos/App.swift")
    assert [s.norm.id for s in macos] == ["adr:11"]  # the rule is scoped to core/chrome
    assert rank_norms(norms, [], path="") == []


def _repo(root: Path) -> Path:
    adr = root / "docs" / "engineering-intelligence" / "adr"
    adr.mkdir(parents=True)
    (adr / "0003-old-permissions.md").write_text("# ADR-0003: Old MV3 permissions\n\n- **Status:** Superseded\n")
    (adr / "0011-permissions.md").write_text(
        "# ADR-0011: MV3 permissions allow-list\n\n- **Status:** Accepted (alex, 2026-12-01)\n"
    )
    return root


def _seed(ws: Workspace, root: Path):
    sync_normative(ws, root)
    stale = approve(
        ws,
        propose(ws, make_candidate(key="rule/old-permissions", evidence=(Evidence(EvidenceKind.DOC, ADR_PATH),))).id,
        "alex",
        "from ADR-0003",
    )
    contested_candidate = make_candidate(
        key="pitfall/permission-prompt",
        title="Permission prompt pitfall",
        body="MV3 permissions prompt appears on every install.",
    )
    contested = approve(ws, propose(ws, contested_candidate).id, "alex", "seen twice")
    ws.experiences.add(
        Experience(
            id="exp_against",
            session_id="s",
            kind=ExperienceKind.TEST_RESULT,
            summary="no prompt",
            source="hook",
            occurred_at=T0,
        )
    )
    revision = propose_supersession(
        ws,
        contested.key,
        "Permission prompt pitfall v2",
        "Prompt appears only on the first install of MV3 permissions.",
        "agent:x",
        "s2",
        (Evidence(EvidenceKind.COMMIT, "abc"),),
    )
    add_evidence(ws, revision.id, "exp_against", against=False)
    from butler_intelligence.domain.link import LinkRelation, MemoryLink

    ws.store.links.add(MemoryLink("exp_against", contested.id, LinkRelation.EVIDENCE_AGAINST))
    return stale, contested, revision


def test_conflicts_are_annotated(ws: Workspace, tmp_path: Path) -> None:
    stale, contested, revision = _seed(ws, _repo(tmp_path / "proj"))
    notes = annotate(ws, ws.knowledge.active())
    assert notes[stale.id] == ("cites ADR-0003, which is superseded",)
    assert "contested: 1 record argues against it" in notes[contested.id][0]
    assert f"a revised version ({revision.id}) is under review" in notes[contested.id]


def test_context_puts_authority_first_and_shows_warnings(ws: Workspace, tmp_path: Path) -> None:
    root = _repo(tmp_path / "proj")
    _stale, contested, _ = _seed(ws, root)
    text = context_for(ws, "MV3 permissions prompt", max_chars=4000)
    assert AUTHORITY_HEADER in text
    assert text.index("ADR-0011") < text.index(contested.key)  # authority before memory
    assert "ADR-0003" not in text.split(AUTHORITY_HEADER)[1].split("\n- [")[0]  # superseded ADR never listed
    assert "⚠ cites ADR-0003, which is superseded" in text
    export_snapshot(ws)
    snap = load_snapshot(ws.config.snapshot_path)
    assert snap.ok and [n.number for n in snap.norms] == [11]
    hook_text = context_from_snapshot(snap, ws.config, "MV3 permissions prompt", T0, max_chars=4000)
    assert hook_text == text  # hooks see exactly what the CLI sees
