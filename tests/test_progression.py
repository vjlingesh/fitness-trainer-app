"""Per-exercise ladder progression: the catalog fields and the rules tying them together.

A catalog may ship no `progression_patterns.yaml`; the loader treats that absence as the
supported case rather than an oversight.

The invariants are checked against a *temporary* catalog rather than the bundled one, because
they are assertions about the loader's rules and a test that only fails when someone edits the
real catalog is a test that passes for the wrong reason. ``load_exercises`` reads exactly one
file, which is what makes a two-entry catalog on disk enough.
"""

from __future__ import annotations

import pytest
import yaml

from fitness_trainer import loader
from fitness_trainer.loader import (
    _check_progression_patterns,
    exercise_ids,
    load_exercises,
    load_progression_patterns,
    load_roadmap,
)
from fitness_trainer.models import Exercise


def _exercise(**overrides) -> dict:
    """One valid exercises.yaml row, so each test states only what it is about."""
    row = {
        "id": "step_down",
        "name": "Eccentric Step-Down",
        "muscles": ["quads"],
        "pattern": "squat",
        "gym": "Step down from a box.",
        "home": "Step down from a stair.",
    }
    row.update(overrides)
    return row


@pytest.fixture
def catalog_dir(tmp_path):
    """A throwaway catalog directory, with the module-global path put back afterwards."""
    original = loader.CATALOG

    def write(rows: list[dict], patterns: list[dict] | None = None):
        (tmp_path / "exercises.yaml").write_text(yaml.safe_dump(rows), encoding="utf-8")
        if patterns is not None:
            (tmp_path / "progression_patterns.yaml").write_text(
                yaml.safe_dump(patterns), encoding="utf-8"
            )
        loader.CATALOG = tmp_path
        return tmp_path

    try:
        yield write
    finally:
        loader.CATALOG = original


def test_an_exercise_with_no_ladder_is_untouched(catalog_dir):
    """Most of the catalog opts out, and must keep loading exactly as it did."""
    catalog_dir([_exercise()])
    ex = load_exercises()["step_down"]
    assert ex.ladder == []
    assert ex.progression_pattern == ""


def test_a_ladder_must_contain_its_own_exercise(catalog_dir):
    """Otherwise the exercise has no defined starting rung — a silent no-op, not an error."""
    catalog_dir(
        [
            _exercise(ladder=["step_down_easy"], progression_pattern="single_leg_squat"),
            _exercise(id="step_down_easy", name="Easy"),
        ]
    )
    with pytest.raises(ValueError, match="does not contain its own id"):
        load_exercises()


def test_only_the_anchor_declares_the_ladder(catalog_dir):
    """Two stateful entries in one ladder disagree about which rung is current, and the
    ladder never advances — the rung a set is logged against is the substituted one."""
    catalog_dir(
        [
            _exercise(
                ladder=["step_down", "step_down_hard"], progression_pattern="single_leg_squat"
            ),
            _exercise(
                id="step_down_hard",
                name="Hard",
                ladder=["step_down", "step_down_hard"],
                progression_pattern="single_leg_squat",
            ),
        ]
    )
    with pytest.raises(ValueError, match="must not declare a ladder of its own"):
        load_exercises()


def test_a_rung_belongs_to_one_ladder(catalog_dir):
    """Otherwise which anchor owns its state is undefined."""
    catalog_dir(
        [
            _exercise(ladder=["step_down", "shared"], progression_pattern="single_leg_squat"),
            _exercise(
                id="other", name="Other", ladder=["other", "shared"], progression_pattern="hinge"
            ),
            _exercise(id="shared", name="Shared"),
        ]
    )
    with pytest.raises(ValueError, match="a rung belongs to one ladder"):
        load_exercises()


def test_a_ladder_must_not_name_a_missing_exercise(catalog_dir):
    """A rung that resolves to nothing would substitute a null into the session."""
    catalog_dir(
        [
            _exercise(ladder=["step_down", "nope"], progression_pattern="single_leg_squat"),
        ]
    )
    with pytest.raises(ValueError, match="ladder names 'nope'"):
        load_exercises()


def test_a_ladder_requires_a_progression_pattern(catalog_dir):
    """A ladder with no criteria has nothing to move along it."""
    catalog_dir([_exercise(ladder=["step_down"])])
    with pytest.raises(ValueError, match="has a ladder but no progression_pattern"):
        load_exercises()


def test_a_progression_pattern_must_exist(catalog_dir):
    """Spanning two files is exactly the rule that rots quietly."""
    exercises = {"step_down": Exercise(**_exercise(progression_pattern="ghost"))}
    with pytest.raises(ValueError, match="is not in progression_patterns.yaml"):
        _check_progression_patterns(exercises, {})


def test_a_catalog_with_no_pattern_file_loads_empty(catalog_dir):
    """A catalog with no ladders ships no such file, and load_roadmap runs against it."""
    catalog_dir([_exercise()])
    assert load_progression_patterns() == {}


# --- The bundled catalog ----------------------------------------------------------------
#
# These load the bundled catalog, so they are assertions about the plan, not about the loader.


@pytest.fixture(scope="module")
def catalog():
    return load_roadmap()


def test_the_hinge_is_not_strict_here(catalog):
    """The example catalog progresses the hinge on mild discomfort. A catalog written for
    someone with a back condition may make it stricter."""
    hinge = catalog.progression_patterns["hinge"]
    assert hinge.advance_max_pain == "mild"
    assert hinge.regress_missed_sessions == 2


def test_every_pattern_advances_on_something(catalog):
    for pattern in catalog.progression_patterns.values():
        assert pattern.advance_sessions > 0, pattern.id


def test_no_session_slot_names_a_rung_directly(catalog):
    """A rung enters a session only through ladder substitution. A slot naming one directly
    would pin that variant forever, which is the bug the whole feature exists to remove."""
    rungs = {rung for ex in catalog.exercises.values() for rung in ex.ladder if rung != ex.id}
    named = {
        exercise_id
        for phase in catalog.phases
        for day in phase.week
        for slot in day.slots
        for exercise_id in (exercise_ids(slot, catalog.exercises) + slot.warmup + slot.cooldown)
    }
    assert not (rungs & named), sorted(rungs & named)


def test_the_catalog_defines_progression_patterns(catalog):
    assert catalog.progression_patterns, "progression_patterns.yaml must load"
    assert "single_leg_squat" in catalog.progression_patterns


def test_an_isometric_pattern_has_no_rep_target(catalog):
    """SetLog stores reps and weight, never a hold duration, so a held isometric has no
    number to check, and claiming one would invent a threshold nothing could measure."""
    isometric = catalog.progression_patterns["isometric_rehab"]
    assert isometric.advance_min_reps is None
    assert isometric.regress_missed_sessions is None


def test_the_library_ships_ladders_for_hinge_knee_shoulder_and_push(catalog):
    """The bundled library carries one progression ladder per common progression: hinge,
    single-leg knee work, shoulder external rotation and the push-up."""
    anchors = {ex.id for ex in catalog.exercises.values() if ex.ladder}
    assert {"rdl", "split_squat", "step_down", "external_rotation", "pushup"} <= anchors
