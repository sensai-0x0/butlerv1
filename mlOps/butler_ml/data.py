"""Typed, validated loading of the synthetic dataset.

Every record is parsed through a pydantic model at the boundary, so a malformed row
fails loudly with its file and line number instead of silently skewing a model.
"""

from __future__ import annotations

import json
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import TypeVar

from pydantic import BaseModel, ConfigDict, ValidationError

DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "synthetic"


class _Row(BaseModel):
    model_config = ConfigDict(extra="ignore", frozen=True)


class Action(_Row):
    action_id: str
    execution_id: str
    step_id: str
    operation: str
    provider: str
    status: str
    created_at: str


class ExecutionStep(_Row):
    step_id: str
    status: str
    action_id: str | None


class Execution(_Row):
    execution_id: str
    workflow_id: str
    user_id: str
    status: str
    started_at: str
    steps: tuple[ExecutionStep, ...]


class WorkflowStepDef(_Row):
    step_id: str
    operation: str
    provider: str
    depends_on: tuple[str, ...]


class WorkflowDefinition(_Row):
    workflow_id: str
    name: str
    category: str
    steps: tuple[WorkflowStepDef, ...]


class EventSource(_Row):
    integration: str


class EventContext(_Row):
    session_id: str
    activity_id: str


class Event(_Row):
    event_id: str
    event_type: str
    occurred_at: str
    source: EventSource
    context: EventContext


class Activity(_Row):
    activity_id: str
    session_id: str
    user_id: str
    activity_type: str


class GroundTruthLabel(_Row):
    label_id: str
    user_id: str
    workflow_id: str
    supporting_execution_ids: tuple[str, ...]
    split: str


class DataError(ValueError):
    """Raised when a dataset file is missing or a row fails validation."""


M = TypeVar("M", bound=BaseModel)


def _read_jsonl(path: Path, model: type[M]) -> tuple[M, ...]:
    if not path.is_file():
        raise DataError(f"dataset file not found: {path}")
    return tuple(_parse_lines(path, model))


def _parse_lines(path: Path, model: type[M]) -> Iterator[M]:
    with path.open(encoding="utf-8") as handle:
        for line_no, line in enumerate(handle, start=1):
            if not line.strip():
                continue
            try:
                yield model.model_validate(json.loads(line))
            except (json.JSONDecodeError, ValidationError) as exc:
                raise DataError(f"{path.name}:{line_no}: {exc}") from exc


@dataclass(frozen=True)
class Dataset:
    actions: tuple[Action, ...]
    executions: tuple[Execution, ...]
    workflows: tuple[WorkflowDefinition, ...]
    events: tuple[Event, ...]
    activities: tuple[Activity, ...]
    labels: tuple[GroundTruthLabel, ...]

    def workflow_names(self) -> dict[str, str]:
        return {w.workflow_id: w.name for w in self.workflows}


def load_dataset(data_dir: Path = DATA_DIR) -> Dataset:
    return Dataset(
        actions=_read_jsonl(data_dir / "actions.jsonl", Action),
        executions=_read_jsonl(data_dir / "workflow_executions.jsonl", Execution),
        workflows=_read_jsonl(data_dir / "workflow_definitions.jsonl", WorkflowDefinition),
        events=_read_jsonl(data_dir / "events.jsonl", Event),
        activities=_read_jsonl(data_dir / "activities.jsonl", Activity),
        labels=_read_jsonl(data_dir / "ground_truth_labels.jsonl", GroundTruthLabel),
    )
