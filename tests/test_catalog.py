"""Data-integrity tests: the catalog must load and cross-references must resolve."""

from __future__ import annotations

import pytest

from fitness_trainer import loader
from fitness_trainer.loader import exercise_ids, load_classes, load_roadmap


def _referenced_ids(detail: str) -> list[str]:
    return [x.strip() for x in detail.split(",") if x.strip()]


def test_roadmap_loads():
    rm = load_roadmap()
    assert rm.exercises
    assert rm.supplements
    assert rm.phases
    assert rm.nutrition.targets.protein_g >= 135


def test_schedule_exercise_ids_resolve():
    """Every exercise id in an id-list slot must exist in the catalog.

    Strength and cardio slots are always id lists. Mobility slots are checked too when
    they name at least one real exercise — the home prehab slots do, and a typo there
    would otherwise be dropped silently by ``exercise_ids`` and just shorten the derived
    muscles. Class and rest details are prose and are skipped.
    """
    rm = load_roadmap()
    known = set(rm.exercises)
    missing: list[str] = []
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                is_id_list = slot.kind in ("strength", "cardio") or (
                    slot.kind == "mobility" and exercise_ids(slot, rm.exercises)
                )
                if not is_id_list:
                    continue
                for eid in _referenced_ids(slot.detail):
                    if eid not in known:
                        missing.append(f"{phase.id}/{day.day}: {eid}")
    assert not missing, f"unknown exercise ids: {missing}"


def test_nutrition_hits_protein_floor():
    """Every day (incl. lower-protein veg days) must clear the 1.6 g/kg floor (~115 g).
    Veg days sit below target on purpose and are topped up with an extra scoop."""
    rm = load_roadmap()
    floor = 115
    for day, meals in rm.nutrition.week.items():
        total = sum(m.protein_g for m in meals)
        assert total >= floor, f"{day} protein {total} under the {floor} g floor"


def test_nothing_is_missing_from_the_shelf():
    """The catalog is the real inventory. An owned:false entry means "go buy this" and the
    app shows a "not bought yet" note, so a stale flag is a visible lie on the phone."""
    rm = load_roadmap()
    assert {s.id for s in rm.supplements if not s.owned} == set()


def test_duplicate_class_names_are_rejected(monkeypatch):
    """Two entries sharing a name would give the swap picker two rows that both write the
    same SessionLog -- LogStore.session keys it by (date, title) alone."""
    rows = [
        {
            "id": "a",
            "name": "Flow Yoga",
            "room": "Studio A",
            "kind": "mobility",
            "muscles": ["core"],
            "note": "",
        },
        {
            "id": "b",
            "name": "Flow Yoga",
            "room": "Studio B",
            "kind": "class",
            "muscles": ["glutes"],
            "note": "",
        },
    ]
    monkeypatch.setattr(loader, "_read", lambda name: rows)
    with pytest.raises(ValueError, match="duplicate name"):
        load_classes()


def test_phase_rooms_cover_every_referenced_class():
    """A phase must actually be able to book every class its slots ref -- this is the
    positive half of the check `load_phases` enforces at load time."""
    rm = load_roadmap()
    by_id = {c.id: c for c in rm.classes}
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                if not slot.ref:
                    continue
                assert by_id[slot.ref].room in phase.rooms, (
                    f"{phase.id}/{day.day}: class '{slot.ref}' is in room "
                    f"'{by_id[slot.ref].room}', not in {phase.rooms}"
                )


def test_ref_slots_agree_with_their_class_on_kind():
    """A `class`-kind slot ref'd to a `mobility` class (or vice versa) would credit or deny
    a training exposure the class was never rated for — `load_phases` refuses to load one,
    so this just pins that every slot in the catalog today agrees."""
    rm = load_roadmap()
    by_id = {c.id: c for c in rm.classes}
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                if not slot.ref:
                    continue
                assert slot.kind == by_id[slot.ref].kind, (
                    f"{phase.id}/{day.day}: slot kind '{slot.kind}' disagrees with "
                    f"class '{slot.ref}' ({by_id[slot.ref].kind})"
                )
