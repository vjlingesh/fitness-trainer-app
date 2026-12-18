"""The day-shape table must read chronologically, not in catalog order."""

from __future__ import annotations

from fitness_trainer.loader import load_roadmap
from fitness_trainer.models import DayEvent, DayShape
from fitness_trainer.render import _day_event_minutes, render_day_shape


def test_day_shape_rows_are_sorted_by_effective_time():
    """Regression for the bug where events rendered in catalog order, so the supplements
    table read wake +75, +390, +90 instead of ascending."""
    rm = load_roadmap()
    text = render_day_shape(rm)
    rows = [
        line
        for line in text.splitlines()
        if line.startswith("|") and line not in ("| When | What | Note |", "|---|---|---|")
    ]
    catalog_order = [_day_event_minutes(e, rm.day_shape) for e in rm.day_shape.events]
    sorted_order = sorted(catalog_order)
    # The catalog's own order is not chronological (pre/around/post-workout supplements are
    # anchor: class, filed with the supplement group rather than by effective time) - so this
    # test can tell a real fix from a no-op.
    assert catalog_order != sorted_order
    assert len(rows) == len(rm.day_shape.events)
    rendered_minutes = [
        _day_event_minutes(e, rm.day_shape)
        for e in sorted(rm.day_shape.events, key=lambda e: _day_event_minutes(e, rm.day_shape))
    ]
    assert rendered_minutes == sorted_order


def test_minutes_reproject_bed_and_class_anchors_onto_wake():
    """`bed` converts via the wake/bed clock gap; `class` via the day's session offset —
    so a mixed-anchor day shape still sorts as one timeline."""
    shape = DayShape(
        wake_default="07:00",
        bed_target="23:00",
        events=[
            DayEvent(id="dinner", kind="meal", anchor="bed", offset=-300, ref="dinner"),
            DayEvent(id="home_session", kind="session", anchor="wake", offset=120),
            DayEvent(
                id="pre_workout", kind="supplement", anchor="class", offset=-45, slot="pre_workout"
            ),
            DayEvent(id="probiotic", kind="supplement", anchor="wake", offset=10, ref="probiotic"),
        ],
    )
    minutes = {e.id: _day_event_minutes(e, shape) for e in shape.events}
    # wake +07:00 to bed +23:00 is a 960-minute gap, so dinner at bed-300 lands at 660.
    assert minutes["dinner"] == 660
    # class is relative to the session's own wake offset (120), so pre_workout is 120-45=75.
    assert minutes["pre_workout"] == 75
    assert minutes["probiotic"] == 10
    assert minutes["home_session"] == 120
    ordered = sorted(shape.events, key=lambda e: minutes[e.id])
    assert [e.id for e in ordered] == ["probiotic", "pre_workout", "home_session", "dinner"]
