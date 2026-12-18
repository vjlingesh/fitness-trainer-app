"""The working week, which this catalog does not declare and the loader must still validate.

The example `day.yaml` states no `work:` block, so the planner places the day as it always
did. A shift that failed to parse must not silently become no shift at all, or the plan would
place breakfast after the user has already left for work.

Absent is the case the bundled catalog exercises; malformed is the case only a hand-built
input can reach.
"""

from __future__ import annotations

import pytest

from fitness_trainer.loader import _load_work, load_roadmap


def test_no_shift_at_all_is_valid():
    """A day with no shift is placed the way it always was — the bundled catalog is this case."""
    work = _load_work({})
    assert work.shifts == []
    assert work.commute_minutes == 0


def test_this_catalog_declares_no_shift():
    work = load_roadmap().day_shape.work
    assert work.shifts == []
    assert work.commute_minutes == 0


def test_a_malformed_shift_is_rejected_rather_than_silently_dropped():
    """The one outcome worse than having no shift is having one nobody can see stopped working."""
    with pytest.raises(ValueError, match="not a weekday"):
        _load_work({"shifts": [{"day": "Funday", "start": "08:00", "end": "16:00"}]})

    with pytest.raises(ValueError, match="ends before it starts"):
        _load_work({"shifts": [{"day": "Mon", "start": "16:00", "end": "08:00"}]})

    with pytest.raises(ValueError, match="more than one shift"):
        _load_work(
            {
                "shifts": [
                    {"day": "Mon", "start": "08:00", "end": "12:00"},
                    {"day": "Mon", "start": "13:00", "end": "17:00"},
                ]
            }
        )

    with pytest.raises(ValueError, match="cannot be negative"):
        _load_work({"commute_minutes": -10})


def test_a_well_formed_shift_parses():
    """The positive case has no catalog to come from here, so it is built by hand.

    Without it the file would only ever prove the loader can say no, which is the half that
    stays green when the parser stops parsing.
    """
    work = _load_work(
        {"commute_minutes": 30, "shifts": [{"day": "Mon", "start": "08:00", "end": "16:00"}]}
    )
    assert work.commute_minutes == 30
    assert [(s.day, s.start, s.end) for s in work.shifts] == [("Mon", "08:00", "16:00")]


def test_every_supplement_travels_unless_it_says_otherwise():
    """`portable` defaults to True, so an unstated one packs — same wire shape as droid's."""
    assert all(s.portable for s in load_roadmap().supplements)
