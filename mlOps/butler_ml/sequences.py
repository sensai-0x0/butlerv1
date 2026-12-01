"""Turns executions and events into token sequences, plus a leakage-free split.

The browser extension only sees which granted site a tab is on, so the deployable
recognizer is trained on executions projected onto those sites. Keep
`BROWSER_SITES` in step with `SITE_PRESETS` in core/chrome/workflow-mirror/src/core/sites.ts.
"""

from __future__ import annotations

import hashlib
from collections import defaultdict
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from typing import Literal

from .data import Dataset, Execution

Split = Literal["train", "val", "test"]

# Providers in the dataset that map to a Chrome site preset id.
BROWSER_SITES: frozenset[str] = frozenset({"github", "linear", "notion", "chatgpt", "claude"})
OTHER_CLASS = "other"
SPLIT_FRACTIONS = (0.70, 0.15)  # train, val; remainder is test


@dataclass(frozen=True)
class LabelledSequence:
    source_id: str
    label: str
    tokens: tuple[str, ...]
    split: Split


def collapse_repeats(tokens: Iterable[str]) -> tuple[str, ...]:
    """Drops consecutive duplicates; the extension trail does the same for repeat visits."""
    out: list[str] = []
    for token in tokens:
        if not out or out[-1] != token:
            out.append(token)
    return tuple(out)


def stable_rank(key: str) -> str:
    return hashlib.sha256(key.encode("utf-8")).hexdigest()


def stratified_split(executions: Sequence[Execution]) -> dict[str, Split]:
    """Deterministic per-workflow 70/15/15 split keyed by execution id hash."""
    by_workflow: dict[str, list[Execution]] = defaultdict(list)
    for execution in executions:
        by_workflow[execution.workflow_id].append(execution)
    assignment: dict[str, Split] = {}
    for group in by_workflow.values():
        ordered = sorted(group, key=lambda e: stable_rank(e.execution_id))
        n_train = round(len(ordered) * SPLIT_FRACTIONS[0])
        n_val = round(len(ordered) * SPLIT_FRACTIONS[1])
        for i, execution in enumerate(ordered):
            assignment[execution.execution_id] = (
                "train" if i < n_train else "val" if i < n_train + n_val else "test"
            )
    return assignment


def _step_order(step_id: str) -> int:
    digits = "".join(ch for ch in step_id if ch.isdigit())
    return int(digits) if digits else 0


def execution_tokens(dataset: Dataset, vocabulary: Literal["provider", "operation"]) -> dict[str, tuple[str, ...]]:
    """Ordered tokens for each execution, built only from actions that actually ran."""
    by_execution: dict[str, list[tuple[int, str]]] = defaultdict(list)
    for action in dataset.actions:
        token = action.provider if vocabulary == "provider" else f"{action.provider}:{action.operation}"
        by_execution[action.execution_id].append((_step_order(action.step_id), token))
    return {eid: tuple(t for _, t in sorted(steps)) for eid, steps in by_execution.items()}


def browser_projection(tokens: Iterable[str]) -> tuple[str, ...]:
    return collapse_repeats(t for t in tokens if t in BROWSER_SITES)


def execution_sequences(dataset: Dataset, *, browser_only: bool) -> tuple[LabelledSequence, ...]:
    split = stratified_split(dataset.executions)
    vocabulary = "provider" if browser_only else "operation"
    tokens = execution_tokens(dataset, vocabulary)
    out: list[LabelledSequence] = []
    for execution in dataset.executions:
        raw = tokens.get(execution.execution_id, ())
        seq = browser_projection(raw) if browser_only else raw
        if len(seq) >= 2:
            out.append(LabelledSequence(execution.execution_id, execution.workflow_id, seq, split[execution.execution_id]))
    return tuple(out)


def prefixes(sequence: LabelledSequence, min_len: int = 2) -> tuple[LabelledSequence, ...]:
    """Every prefix of length >= min_len, so the model learns to name a run in progress."""
    return tuple(
        LabelledSequence(sequence.source_id, sequence.label, sequence.tokens[:k], sequence.split)
        for k in range(min_len, len(sequence.tokens) + 1)
    )


def background_windows(
    dataset: Dataset, *, max_len: int = 6, stride: int = 3
) -> tuple[LabelledSequence, ...]:
    """Unstructured browsing used as the `other` class.

    The event stream carries no workflow structure (see audit.py), which makes it a
    fair stand-in for ordinary site hopping that should not be named as a workflow.
    Windows are split by session hash so one session never straddles splits.
    """
    by_session: dict[str, list[tuple[str, str]]] = defaultdict(list)
    for event in dataset.events:
        if event.source.integration in BROWSER_SITES:
            by_session[event.context.session_id].append((event.occurred_at, event.source.integration))
    out: list[LabelledSequence] = []
    for session_id, items in sorted(by_session.items()):
        seq = collapse_repeats(site for _, site in sorted(items))
        rank = int(stable_rank(session_id)[:8], 16) / 0xFFFFFFFF
        split: Split = "train" if rank < SPLIT_FRACTIONS[0] else "val" if rank < sum(SPLIT_FRACTIONS) else "test"
        for start in range(0, max(1, len(seq) - 1), stride):
            window = seq[start : start + max_len]
            if len(window) >= 2:
                out.append(LabelledSequence(f"{session_id}@{start}", OTHER_CLASS, window, split))
    return tuple(out)


def featurize(tokens: Sequence[str]) -> dict[str, int]:
    """Unigram and bigram counts. Mirrored exactly by the TypeScript runtime."""
    features: dict[str, int] = defaultdict(int)
    for token in tokens:
        features[f"u:{token}"] += 1
    for a, b in zip(tokens, tokens[1:]):
        features[f"b:{a}>{b}"] += 1
    return dict(features)
