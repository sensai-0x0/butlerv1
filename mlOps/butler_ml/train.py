"""Trains every Butler model, writes artifacts and a report, and ships the browser model.

    uv run python -m butler_ml.train            # train, evaluate, export
    uv run python -m butler_ml.train --mlflow   # also log the run to ./mlruns

Outputs are deterministic for a given dataset, so re-running produces identical files.
"""

from __future__ import annotations

import argparse
import json
import logging
from pathlib import Path

from .audit import run_audit
from .data import DATA_DIR, Dataset, load_dataset
from .next_step import evaluate_markov, export_markov, train_markov
from .recognizer import TrainedRecognizer, evaluate, export, train_recognizer
from .report import write_report
from .sequences import (
    LabelledSequence,
    background_windows,
    execution_sequences,
    execution_tokens,
    prefixes,
    stratified_split,
)

log = logging.getLogger("butler_ml")

ROOT = Path(__file__).resolve().parent.parent
ARTIFACTS = ROOT / "artifacts"
REPORTS = ROOT / "reports"
EXTENSION_MODELS = ROOT.parent / "core" / "chrome" / "workflow-mirror" / "src" / "models"
PARITY_CASES = 40


def _by_split(seqs: tuple[LabelledSequence, ...]) -> dict[str, list[LabelledSequence]]:
    out: dict[str, list[LabelledSequence]] = {"train": [], "val": [], "test": []}
    for s in seqs:
        out[s.split].append(s)
    return out


def _with_prefixes(seqs: tuple[LabelledSequence, ...]) -> tuple[LabelledSequence, ...]:
    return tuple(p for s in seqs for p in prefixes(s))


def _train_variant(seqs: tuple[LabelledSequence, ...]) -> tuple[TrainedRecognizer, dict[str, object]]:
    split = _by_split(seqs)
    recognizer = train_recognizer(split["train"], split["val"])
    return recognizer, evaluate(recognizer, split["test"])


def _parity_fixture(recognizer: TrainedRecognizer, test: list[LabelledSequence]) -> list[dict[str, object]]:
    """Python's predictions on held-out runs; the TypeScript runtime must match them."""
    cases = sorted(test, key=lambda s: (s.source_id, len(s.tokens)))[:: max(1, len(test) // PARITY_CASES)]
    proba = recognizer.predict_proba([c.tokens for c in cases])
    return [
        {
            "sites": list(c.tokens),
            "expectedClass": recognizer.classes[int(row.argmax())],
            "expectedConfidence": round(float(row.max()), 6),
        }
        for c, row in zip(cases[:PARITY_CASES], proba)
    ]


def _write_json(path: Path, payload: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    log.info("wrote %s", path.relative_to(ROOT.parent))


def _next_step(dataset: Dataset) -> tuple[dict[str, object], dict[str, object]]:
    split = stratified_split(dataset.executions)
    tokens = execution_tokens(dataset, "operation")
    train = [t for eid, t in tokens.items() if split.get(eid) == "train"]
    test = [t for eid, t in tokens.items() if split.get(eid) == "test"]
    model = train_markov(train)
    return evaluate_markov(model, test), export_markov(model, model_id="next-step", trained_on=_dataset_id())


def _dataset_id() -> str:
    meta = json.loads((DATA_DIR / "metadata.json").read_text(encoding="utf-8"))
    return f"{meta['dataset_id']}@{meta['generated_at']}"


def run(*, use_mlflow: bool, ship: bool) -> dict[str, object]:
    dataset = load_dataset()
    names = dataset.workflow_names()
    trained_on = _dataset_id()

    browser_seqs = _with_prefixes(execution_sequences(dataset, browser_only=True)) + background_windows(dataset)
    browser, browser_metrics = _train_variant(browser_seqs)
    full, full_metrics = _train_variant(_with_prefixes(execution_sequences(dataset, browser_only=False)))
    next_metrics, next_export = _next_step(dataset)

    metrics: dict[str, object] = {
        "dataset": trained_on,
        "audit": run_audit(dataset),
        "workflow_recognizer_browser": browser_metrics,
        "workflow_recognizer_full": full_metrics,
        "next_step": next_metrics,
    }
    browser_export = export(browser, names, model_id="workflow-recognizer.browser", trained_on=trained_on)
    _write_json(ARTIFACTS / "workflow-recognizer.browser.json", browser_export)
    _write_json(ARTIFACTS / "workflow-recognizer.full.json", export(full, names, model_id="workflow-recognizer.full", trained_on=trained_on))
    _write_json(ARTIFACTS / "next-step.json", next_export)
    _write_json(REPORTS / "metrics.json", metrics)
    write_report(REPORTS / "REPORT.md", metrics)

    if ship:
        _write_json(EXTENSION_MODELS / "workflow-recognizer.json", browser_export)
        test = _by_split(browser_seqs)["test"]
        _write_json(EXTENSION_MODELS / "workflow-recognizer.fixture.json", _parity_fixture(browser, test))
    if use_mlflow:
        _log_mlflow(metrics)
    return metrics


def _log_mlflow(metrics: dict[str, object]) -> None:
    import mlflow  # imported lazily: heavy, and optional

    mlflow.set_tracking_uri(f"file://{ROOT / 'mlruns'}")
    mlflow.set_experiment("butler")
    with mlflow.start_run(run_name="train"):
        for section in ("workflow_recognizer_browser", "workflow_recognizer_full", "next_step"):
            for key, value in dict(metrics[section]).items():  # type: ignore[arg-type]
                if isinstance(value, (int, float)):
                    mlflow.log_metric(f"{section}.{key}", value)
        mlflow.log_artifacts(str(ARTIFACTS), artifact_path="models")
        mlflow.log_artifact(str(REPORTS / "REPORT.md"))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mlflow", action="store_true", help="log the run to ./mlruns")
    parser.add_argument("--no-ship", action="store_true", help="do not copy the browser model into the extension")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    metrics = run(use_mlflow=args.mlflow, ship=not args.no_ship)
    log.info(json.dumps({k: v for k, v in metrics.items() if k != "audit"}, indent=2))


if __name__ == "__main__":
    main()
