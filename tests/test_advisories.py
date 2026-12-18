"""The advisory field's closed set, validated at load.

An unvalidated string the engine branches on drifts silently: the failure is a condition that
never fires, which nobody sees. Same lesson `pattern` taught, applied before the field has any
entries to get wrong.
"""

from __future__ import annotations

import pytest

from fitness_trainer.loader import _check_advisories, load_exercises
from fitness_trainer.models import Advisory, Exercise


def _exercise(advisories: list[Advisory]) -> Exercise:
    return Exercise(
        id="ohp",
        name="Overhead press",
        muscles=["front_delts"],
        pattern="push",
        gym="Barbell overhead press",
        home="Band overhead press",
        advisories=advisories,
    )


def test_accepts_one_of_each_kind():
    ex = _exercise(
        [
            Advisory(when="muscle_hot", threshold=0.6, say="Shoulders still owe recovery."),
            Advisory(when="pain_recent", severity="mild", within_days=7, say="This hurt."),
            Advisory(when="ladder_held", say="This rung is held."),
            Advisory(when="phase_in", phases=["deload"], say="Not in the deload block."),
            Advisory(when="cycle_heavy", say="Heavy day — leave the pressing."),
        ]
    )
    _check_advisories(ex, phases={"deload", "build"})


def test_rejects_unknown_kind():
    with pytest.raises(ValueError, match="advisory 'muscle_warm' is not one of"):
        _check_advisories(_exercise([Advisory(when="muscle_warm", say="x")]), phases=set())


def test_rejects_empty_say():
    """A condition with no prose still discounts the score, and says nothing about why."""
    with pytest.raises(ValueError, match="advisory 'muscle_hot' states no say"):
        _check_advisories(_exercise([Advisory(when="muscle_hot", say="  ")]), phases=set())


def test_rejects_threshold_out_of_range():
    with pytest.raises(ValueError, match="threshold 1.4"):
        _check_advisories(
            _exercise([Advisory(when="muscle_hot", threshold=1.4, say="x")]), phases=set()
        )


def test_rejects_unknown_severity():
    with pytest.raises(ValueError, match="severity 'agony'"):
        _check_advisories(
            _exercise([Advisory(when="pain_recent", severity="agony", say="x")]), phases=set()
        )


def test_rejects_non_positive_within_days():
    with pytest.raises(ValueError, match="within_days 0"):
        _check_advisories(
            _exercise([Advisory(when="pain_recent", within_days=0, say="x")]), phases=set()
        )


def test_rejects_unknown_phase_id():
    with pytest.raises(ValueError, match="names no phase 'bulk'"):
        _check_advisories(
            _exercise([Advisory(when="phase_in", phases=["bulk"], say="x")]), phases={"deload"}
        )


def test_phase_in_requires_at_least_one_phase():
    """Otherwise it is a condition that can never fire, which is the failure being designed out."""
    with pytest.raises(ValueError, match="phase_in names no phases"):
        _check_advisories(_exercise([Advisory(when="phase_in", say="x")]), phases={"deload"})


def test_the_real_catalog_still_loads():
    load_exercises()
