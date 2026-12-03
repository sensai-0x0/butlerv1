"""Behaviour bundles on the Supervisor side (S6): the baseline, and candidates built by applying a proposal.

The baseline is the runtime's own built-in behaviour (`butler_runtime.runtime.behaviour.default_bundle`), so a
candidate is always "what Butler does today, plus these changes". A candidate must be valid both to the Supervisor's
contract and to the runtime that would run it; it is stored, never deployed: promotion is Swift's, after approval.
"""

from __future__ import annotations

import copy
from collections.abc import Sequence
from typing import Any

from butler_runtime.runtime.behaviour import BundleError, default_bundle, from_document

from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.proposals import ChangeOp


class CandidateError(ValueError):
    """The proposed changes do not produce a bundle the runtime could run."""


def baseline() -> BehaviourBundle:
    return BehaviourBundle.model_validate(default_bundle())


def _walk(document: dict[str, Any], path: str) -> tuple[dict[str, Any], str]:
    parts = path.strip("/").split("/")
    node: Any = document
    for part in parts[:-1]:
        if not isinstance(node, dict) or part not in node:
            raise CandidateError(f"path {path} does not exist in the baseline")
        node = node[part]
    if not isinstance(node, dict):
        raise CandidateError(f"path {path} does not end in an object")
    return node, parts[-1]


def apply_changes(base: BehaviourBundle, changes: Sequence[ChangeOp]) -> BehaviourBundle:
    """RFC 6902-style add/replace/remove on objects only; the result names its parent and must run."""
    before = base.model_dump(mode="json", exclude_none=True)
    before.pop("parent_version", None)
    document = copy.deepcopy(before)
    for change in changes:
        parent, key = _walk(document, change.path)
        if change.op == "add":
            if key in parent:
                raise CandidateError(f"add: {change.path} already exists")
            parent[key] = copy.deepcopy(change.value)
        elif change.op == "replace":
            if key not in parent:
                raise CandidateError(f"replace: {change.path} does not exist")
            parent[key] = copy.deepcopy(change.value)
        else:
            if key not in parent:
                raise CandidateError(f"remove: {change.path} does not exist")
            del parent[key]
    if document == before:  # compared before the parent is named, which alone would change the version
        raise CandidateError("the changes do not change the bundle")
    document["parent_version"] = base.version()
    try:
        candidate = BehaviourBundle.model_validate(document)
        from_document(candidate.model_dump(mode="json", exclude_none=True))  # the runtime must accept it as well
    except (ValueError, BundleError) as error:
        raise CandidateError(f"the candidate is not a runnable bundle: {error}") from error
    return candidate
