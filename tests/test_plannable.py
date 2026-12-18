"""`plannable` — loggable without being prescribable.

The general gym movements added to the catalog (hack squat, dips, stepper) are things to do on
a day you feel like it, not things the app should ever decide for you. Everything in a catalog
is otherwise fair game: `AdaptiveEngine.rebuild` builds its swap pool from every exercise
except `cardio` and `mobility`, in both languages.

Spec: design note 2026-08-30-general-exercise-catalog-design.md
"""

from __future__ import annotations

import pytest
import yaml

from fitness_trainer import loader
from fitness_trainer.export import build_plan
from fitness_trainer.loader import exercise_ids, load_exercises, load_roadmap


def _exercise(**overrides) -> dict:
    row = {
        "id": "step_down",
        "name": "Eccentric Step-Down",
        "muscles": ["quads"],
        "pattern": "squat",
        "group": "squat",
        "gym": "Step down from a box.",
        "home": "Step down from a stair.",
    }
    row.update(overrides)
    return row


@pytest.fixture
def catalog_dir(tmp_path):
    original = loader.CATALOG

    def write(rows: list[dict], groups: list[dict] | None = None):
        (tmp_path / "exercises.yaml").write_text(yaml.safe_dump(rows), encoding="utf-8")
        (tmp_path / "exercise_groups.yaml").write_text(
            yaml.safe_dump(groups or [{"id": "squat", "label": "Squat"}]), encoding="utf-8"
        )
        loader.CATALOG = tmp_path
        return tmp_path

    try:
        yield write
    finally:
        loader.CATALOG = original


# ---- the home-variant rule ----


def test_a_plannable_exercise_still_needs_a_home_variant(catalog_dir):
    """The invariant that keeps a session from ever being blocked, unchanged."""
    catalog_dir([_exercise(home="")])
    with pytest.raises(ValueError, match="home"):
        load_exercises()


def test_an_unplannable_exercise_may_have_no_home_variant(catalog_dir):
    """A hack squat machine has no home variant and inventing one would be fiction.

    It can never be in a session, so it can never block one — which is the only reason the
    rule above exists.
    """
    catalog_dir([_exercise(home="", plannable=False)])
    assert load_exercises()["step_down"].home == ""


# ---- the slot rule ----


def test_a_slot_may_not_name_an_unplannable_exercise():
    """Otherwise the plan prescribes exactly what the engine is forbidden to pick.

    Checked against the real catalog rather than a fixture: this is the invariant a catalog
    edit breaks, and it breaks silently.
    """
    rm = load_roadmap()
    unplannable = {e.id for e in rm.exercises.values() if not e.plannable}
    assert unplannable, "the catalog should carry general, unplannable movements by now"
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                named = set(exercise_ids(slot, rm.exercises))
                named |= set(slot.warmup) | set(slot.cooldown)
                offenders = named & unplannable
                assert not offenders, f"{phase.id}/{day.day}/{slot.title} names {offenders}"


# ---- the wire ----


def test_unplannable_exercises_are_still_exported():
    """They are library and ad-hoc-picker content — omitting them would defeat the point."""
    rm = load_roadmap()
    plan = build_plan(rm)
    assert len(plan["exercises"]) == len(rm.exercises)


@pytest.fixture
def catalog():
    return load_roadmap()


# ---- the record-vs-prescription rule ----

EXCLUSION_MARKERS = (
    "NOT PROGRAMMED",
    "EXCLUDED FROM EVERY",
    "EXCLUDED OUTRIGHT",
)


def test_an_excluded_movement_is_never_selectable(catalog):
    """A movement kept as a RECORD of an exclusion must be unschedulable, or it is not a record.

    A movement whose notes said "deliberately not prescribed" while `plannable` was still true
    shipped once: the prose described the flag, but the engine's swap pool happily included it.

    Prose in `notes:` is not a constraint. `plannable: false` is.
    """
    # `gym`, `home` and `caution` describe THIS movement. `notes` is prose that legitimately
    # discusses others — scaption's notes mention that overhead_press is excluded, which is a
    # statement about a different exercise and must not trip this.
    offenders = sorted(
        e.id
        for e in catalog.exercises.values()
        if e.plannable
        and any(m in f"{e.gym} {e.home} {e.caution}".upper() for m in EXCLUSION_MARKERS)
    )
    assert offenders == [], (
        f"these say they are excluded but the engine may still select them: {offenders}"
    )


def test_both_fields_reach_the_wire():
    plan = build_plan()
    exercises = {e["id"]: e for e in plan["exercises"]}
    assert any(e["plannable"] is False for e in exercises.values())
    assert any(e["caution"] for e in exercises.values())
