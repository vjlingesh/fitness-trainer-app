"""Display grouping for the exercise library — `exercise_groups.yaml` and `group:`.

The second display axis, deliberately separate from `pattern:`. `pattern` is coarse and
load-bearing (`AdaptiveEngine.rebuild` reads it to keep cardio and mobility out of the
swap-in pool), so the finer navigation buckets get their own field rather than subdividing
it. See design note 2026-08-30-exercise-grouping-design.md.
"""

from __future__ import annotations

import pytest
import yaml

from fitness_trainer import loader
from fitness_trainer.export import build_plan
from fitness_trainer.loader import (
    PATTERNS,
    load_exercise_groups,
    load_exercises,
    load_roadmap,
)


def _exercise(**overrides) -> dict:
    """One valid exercises.yaml row, so each test states only what it is about."""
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
    """A throwaway catalog directory, with the module-global path put back afterwards."""
    original = loader.CATALOG

    def write(rows: list[dict], groups: list[dict] | None = None):
        (tmp_path / "exercises.yaml").write_text(yaml.safe_dump(rows), encoding="utf-8")
        if groups is not None:
            (tmp_path / "exercise_groups.yaml").write_text(yaml.safe_dump(groups), encoding="utf-8")
        loader.CATALOG = tmp_path
        return tmp_path

    try:
        yield write
    finally:
        loader.CATALOG = original


_GROUPS = [
    {"id": "squat", "label": "Squat / quad-knee"},
    {"id": "hinge", "label": "Hinge / posterior chain"},
]


# ---- the loader's two hard failures ----


def test_a_group_must_be_declared(catalog_dir):
    catalog_dir([_exercise(group="not_a_group")], _GROUPS)
    with pytest.raises(ValueError, match="not_a_group"):
        load_exercises()


def test_an_exercise_must_declare_a_group_when_the_catalog_has_them(catalog_dir):
    """Absent is not "ungrouped" — it is an exercise that would vanish from the library."""
    catalog_dir([_exercise(group="")], _GROUPS)
    with pytest.raises(ValueError, match="group"):
        load_exercises()


def test_a_catalog_with_no_groups_file_skips_the_check(catalog_dir):
    """A catalog that declares no groups is the behaviour that existed before this field."""
    catalog_dir([_exercise(group="")])
    assert load_exercises()["step_down"].group == ""


def test_an_unknown_pattern_is_rejected(catalog_dir):
    """The guardrail `pattern` never had.

    `progression_pattern` is validated against its own catalog; `pattern` was validated
    against nothing, even though it is the axis the engine branches on.
    """
    catalog_dir([_exercise(pattern="squats")], _GROUPS)
    with pytest.raises(ValueError, match="squats"):
        load_exercises()


def test_every_known_pattern_is_accepted(catalog_dir):
    for pattern in PATTERNS:
        catalog_dir([_exercise(pattern=pattern)], _GROUPS)
        assert load_exercises()["step_down"].pattern == pattern


# ---- ordering is authored, never sorted ----


def test_declared_order_is_preserved(catalog_dir):
    """File order is display order. Alphabetical would put hinge first."""
    catalog_dir([_exercise()], _GROUPS)
    assert [g.id for g in load_exercise_groups()] == ["squat", "hinge"]


def test_a_group_id_is_declared_once(catalog_dir):
    catalog_dir([_exercise()], [*_GROUPS, {"id": "squat", "label": "Squat again"}])
    with pytest.raises(ValueError, match="squat"):
        load_exercise_groups()


# ---- the real catalog ----


@pytest.fixture
def catalog():
    return load_roadmap()


def test_the_catalog_declares_groups(catalog):
    assert len(catalog.exercise_groups) >= 10


def test_every_exercise_is_grouped(catalog):
    ungrouped = [e.id for e in catalog.exercises.values() if not e.group]
    assert ungrouped == []


def test_every_group_holds_at_least_one_exercise(catalog):
    """A declared group with nothing in it renders an empty section header."""
    used = {e.group for e in catalog.exercises.values()}
    assert [g.id for g in catalog.exercise_groups if g.id not in used] == []


def test_no_programme_group_is_as_overloaded_as_prehab_was(catalog):
    """14 in one bucket was the symptom this card existed to fix.

    Scoped to the PROGRAMME sections — the `plannable` ones. The general gym shelf is a
    reference list that grows as movements are added to it, and its size says nothing about
    whether a session's own work is navigable, which is what the 14-entry `prehab` bucket
    actually made hard.
    """
    sizes: dict[str, int] = {}
    for e in catalog.exercises.values():
        if not e.plannable:
            continue
        sizes[e.group] = sizes.get(e.group, 0) + 1
    assert max(sizes.values()) < 14


# ---- the wire ----


def test_the_wire_carries_groups_in_declared_order(catalog):
    """The order IS the payload — the apps iterate it rather than sorting group ids."""
    plan = build_plan(catalog)
    assert [g["id"] for g in plan["groups"]] == [g.id for g in catalog.exercise_groups]
    assert [g["id"] for g in plan["groups"]] != sorted(g["id"] for g in plan["groups"])


def test_every_exported_exercise_resolves_to_an_exported_group(catalog):
    plan = build_plan(catalog)
    declared = {g["id"] for g in plan["groups"]}
    assert {e["group"] for e in plan["exercises"]} <= declared


def test_grouping_breaks_up_the_biggest_pattern_bucket(catalog):
    """What has to be true is that the *largest* library section is smaller than the largest
    `pattern` bucket. "More groups than patterns" is a weak proxy: it passes on a scheme that
    merely renames the buckets."""

    def biggest(key) -> int:
        sizes: dict[str, int] = {}
        for e in catalog.exercises.values():
            k = key(e)
            sizes[k] = sizes.get(k, 0) + 1
        return max(sizes.values())

    assert biggest(lambda e: e.group) < biggest(lambda e: e.pattern)


def test_the_prehab_pattern_is_split_across_groups(catalog):
    prehab = {e.group for e in catalog.exercises.values() if e.pattern == "prehab"}
    assert len(prehab) > 1
