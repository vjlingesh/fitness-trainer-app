"""FT-016 — benchmark `exercise_ids`, the protection floor's only input.

`metrics.yaml` names its benchmarks in prose ("Romanian deadlift"), which nothing in the
engine can read. An explicit id list is what lets `AdaptiveEngine.rebuild` keep a
phase-critical movement when a time box trims the session.

An id must be `plannable`. Protecting a movement the engine is forbidden to select is two
statements of one fact, disagreeing — the same reasoning as the schedule-slot check in
`loader.py`.

Spec: design note 2026-08-31-time-boxed-workout-design.md
"""

from __future__ import annotations

import pytest
import yaml

from fitness_trainer import loader
from fitness_trainer.export import SCHEMA_VERSION, build_plan
from fitness_trainer.loader import load_metrics, load_roadmap


@pytest.fixture
def metrics_dir(tmp_path, monkeypatch):
    """A catalog dir holding only metrics.yaml, with the exercise map injected."""

    def write(benchmarks: list[dict]) -> None:
        (tmp_path / "metrics.yaml").write_text(
            yaml.safe_dump(
                {
                    "baseline": {"weight": "156 lb"},
                    "month_goals": [{"span": "M1-3", "focus": "f", "target": "t"}],
                    "benchmarks": benchmarks,
                }
            ),
            encoding="utf-8",
        )
        monkeypatch.setattr(loader, "CATALOG", tmp_path)

    return write


class _Ex:
    def __init__(self, plannable: bool = True) -> None:
        self.plannable = plannable


def test_absent_exercise_ids_defaults_to_empty(metrics_dir):
    metrics_dir([{"name": "Dead hang", "target": "60 seconds"}])
    metrics = load_metrics(exercises={"rdl": _Ex()})
    assert metrics.benchmarks[0].exercise_ids == []


def test_known_plannable_id_is_accepted(metrics_dir):
    metrics_dir([{"name": "RDL", "target": "1.5x", "exercise_ids": ["rdl"]}])
    metrics = load_metrics(exercises={"rdl": _Ex()})
    assert metrics.benchmarks[0].exercise_ids == ["rdl"]


def test_unknown_id_is_rejected(metrics_dir):
    metrics_dir([{"name": "RDL", "target": "1.5x", "exercise_ids": ["nope"]}])
    with pytest.raises(ValueError, match="no exercise 'nope'"):
        load_metrics(exercises={"rdl": _Ex()})


def test_unplannable_id_is_rejected(metrics_dir):
    metrics_dir([{"name": "Overhead press", "target": "pain-free", "exercise_ids": ["ohp"]}])
    with pytest.raises(ValueError, match="plannable: false"):
        load_metrics(exercises={"ohp": _Ex(plannable=False)})


def test_export_writes_exercise_ids_on_every_benchmark():
    """Swift's synthesised Decodable does not fall back to a property default for an
    absent key, so an empty list must still be written."""
    plan = build_plan(load_roadmap())
    benchmarks = plan["metrics"]["benchmarks"]
    assert benchmarks, "the real catalog declares benchmarks"
    assert all("exerciseIds" in b for b in benchmarks)
    assert any(b["exerciseIds"] for b in benchmarks), "at least one is mapped"


def test_schema_version_is_fifteen():
    assert SCHEMA_VERSION == 15
