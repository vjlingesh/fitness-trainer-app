"""A supplement that is a course, not a habit: a run of doses that steps down and then ends.

`per_week` alone is one number forever. A taper needs that number to change, and it has to
change by *doses taken*, not by calendar date: the bottle arrives whenever it arrives, and a
week away from home shouldn't spend a week of the course. So a step is "this many doses at
this many a week", the phone counts ticks to find the current step, and the course starts on
the first tick rather than on a date written here.
"""

from __future__ import annotations

import pytest

from fitness_trainer.loader import _supplement
from fitness_trainer.models import CourseStep


def _row(**extra) -> dict:
    return {
        "id": "fixture",
        "name": "Fixture",
        "dose": "1",
        "timing": "morning",
        "solubility": "water",
        "with_food": False,
        "rationale": "x",
        "sources": ["fixture — https://example.com"],
        **extra,
    }


def test_a_course_parses_into_steps():
    supplement = _supplement(
        _row(course=[{"doses": 28, "per_week": 7}, {"doses": 4, "per_week": 2}])
    )
    assert supplement.course == [CourseStep(doses=28, per_week=7), CourseStep(doses=4, per_week=2)]


def test_no_course_is_the_ordinary_case():
    assert _supplement(_row()).course == []


def test_a_malformed_course_is_rejected():
    with pytest.raises(ValueError, match="at least one dose"):
        _supplement(_row(course=[{"doses": 0, "per_week": 7}]))

    with pytest.raises(ValueError, match="between 1 and 7"):
        _supplement(_row(course=[{"doses": 10, "per_week": 0}]))

    with pytest.raises(ValueError, match="between 1 and 7"):
        _supplement(_row(course=[{"doses": 10, "per_week": 8}]))

    # Two sources for one weekly number: the phone would have to pick, and it would pick
    # silently.
    with pytest.raises(ValueError, match="both per_week and a course"):
        _supplement(_row(per_week=4, course=[{"doses": 10, "per_week": 7}]))

    # A standby item is never scheduled, so its course could never be ticked through.
    with pytest.raises(ValueError, match="standby"):
        _supplement(_row(standby=True, course=[{"doses": 10, "per_week": 7}]))
