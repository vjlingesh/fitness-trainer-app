"""The plan.json contract the iOS app depends on."""

from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

from fitness_trainer import loader
from fitness_trainer.export import TRAINING_KINDS, build_plan, muscle_targets
from fitness_trainer.loader import load_roadmap
from fitness_trainer.models import Meal


def test_plan_is_json_serialisable():
    json.dumps(build_plan())


def test_every_muscle_is_on_the_body_map_or_ignored():
    """A new exercise must not be able to silently vanish from the heatmap."""
    rm = load_roadmap()
    mapped = {m for g in rm.body.groups for m in g.members} | set(rm.body.ignore)
    used = {m for e in rm.exercises.values() for m in e.muscles}
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                used |= set(slot.muscles)
    # A routine declares what ticking it warms. Same rule: a name the map doesn't know heats
    # nothing, and it does so silently.
    for event in rm.day_shape.events:
        used |= set(event.muscles)
    assert not (used - mapped), f"muscles missing from body.yaml: {sorted(used - mapped)}"


def test_a_groups_parent_exists_and_is_itself_top_level():
    """The readiness list rolls a group up to its parent and stops there.

    Two levels, deliberately: the plate draws every structure it can, the list shows one row
    per region, and the detail is on the tap-through. A parent that itself had a parent would
    make "roll up" mean an unbounded walk, and a parent naming a group that does not exist
    would drop the row out of the list entirely — silently, because a missing key reads as
    "no rollup" rather than as an error.
    """
    rm = load_roadmap()
    by_id = {g.id: g for g in rm.body.groups}
    for group in rm.body.groups:
        if not group.parent:
            continue
        assert group.parent != group.id, f"{group.id} is its own parent"
        parent = by_id.get(group.parent)
        assert parent is not None, f"{group.id} rolls up to '{group.parent}', which is not a group"
        assert not parent.parent, (
            f"{group.id} rolls up to {parent.id}, which itself rolls up to {parent.parent} — "
            f"the list is two levels, not a chain"
        )


def test_a_parent_and_its_children_sit_on_the_same_side():
    """A rolled-up row is one entry in a list sorted by where it is on the figure. A parent
    on the front with a child on the back would put the child's heat under a front heading."""
    rm = load_roadmap()
    by_id = {g.id: g for g in rm.body.groups}
    for group in rm.body.groups:
        if not group.parent:
            continue
        assert group.side == by_id[group.parent].side, (
            f"{group.id} is {group.side} but rolls up to {group.parent}, which is "
            f"{by_id[group.parent].side}"
        )


def test_body_groups_do_not_overlap():
    rm = load_roadmap()
    seen: set[str] = set()
    for group in rm.body.groups:
        overlap = seen & set(group.members)
        assert not overlap, f"{group.id} repeats {sorted(overlap)}"
        seen |= set(group.members)


def test_training_slots_all_declare_muscles():
    """Otherwise the adaptive engine cannot credit the work."""
    rm = load_roadmap()
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                if slot.kind in TRAINING_KINDS:
                    assert slot.muscles, f"{phase.id} {day.day} '{slot.title}' has no muscles"


def test_muscle_targets_cover_the_big_movers():
    """Every phase must train the priority groups, and the posterior chain twice."""
    rm = load_roadmap()
    for phase in rm.phases:
        targets = muscle_targets(phase, rm.exercises)
        for muscle in ("glutes", "hamstrings", "quads", "core", "mid_back"):
            assert targets.get(muscle, 0) >= 1, f"{phase.id}: {muscle} never trained"
        for muscle in ("glutes", "core"):
            assert targets.get(muscle, 0) >= 2, f"{phase.id}: {muscle} target too low"


def test_booked_classes_carry_a_clock_time():
    """The day planner pins classes; a class without a time would silently float."""
    for phase in load_roadmap().phases:
        for day in phase.week:
            for slot in day.slots:
                if slot.ref:
                    assert slot.time, f"{phase.id} {day.day} '{slot.title}' has no time"
                    assert len(slot.time) == 5 and slot.time[2] == ":", slot.time


def test_supplement_ids_are_unique():
    ids = [s.id for s in load_roadmap().supplements]
    assert len(ids) == len(set(ids)), "duplicate supplement id"


def test_day_shape_events_resolve():
    """load_day_shape validates on load - this pins the contract the app decodes."""
    shape = build_plan()["dayShape"]
    assert shape["events"], "no day shape events"
    for event in shape["events"]:
        assert event["kind"] in {"supplement", "meal", "session", "routine", "winddown", "sleep"}
        assert event["anchor"] in {"wake", "bed", "class"}


def test_the_morning_block_waits_an_hour_after_waking():
    """Not a preference. Discs are at their most hydrated on waking - intradiscal pressure
    ~240% of its bedtime value, bending stress on the disc ~300% - and an hour upright is
    what discharges it. A `latest` cap would undo the offset on a late wake, so there
    mustn't be one, and nothing in the block may load spinal flexion."""
    rm = load_roadmap()
    # Scoped to this one event, not every `kind: routine` - midday_walk and cold_plunge
    # are routines too now, and their latest caps are legitimate constraints of their own.
    routines = [e for e in rm.day_shape.events if e.id == "morning_mobility"]
    assert routines, "the morning mobility block is gone"
    for event in routines:
        assert event.anchor == "wake"
        assert event.offset >= 60, f"{event.id} runs {event.offset} min after waking"
        assert not event.latest, f"{event.id} has a cap that can pull it back under the hour"
        # `prehab` joins mobility and warmup here. The constraint this guard exists for is
        # "nothing in the block loads spinal flexion", and pattern was only ever a proxy for
        # it. The proxy broke on the first prehab drill that genuinely belongs: a chin tuck is
        # a nod against nothing, and a wall slide is unloaded scapular tracking — neither is
        # loaded work and neither flexes the spine. The patterns that ARE excluded are the
        # loaded ones (squat, hinge, push, pull, carry), which is what the guard is for.
        for ex_id in event.exercises:
            assert rm.exercises[ex_id].pattern in {"mobility", "warmup", "prehab"}, (
                f"{ex_id} is loaded work, not a morning mobility drill"
            )

    # The compensating check for widening that allow-list. A prehab drill may carry `muscles:`
    # where a mobility one doesn't — chin_tuck names deep_neck_flexors — so the risk the
    # allow-list stops catching is a real training movement being demoted into the daily block
    # and counted twice: once as a two-minute habit and once as a working set.
    block = {ex for e in routines for ex in e.exercises}
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                working = {t.strip() for t in (slot.detail or "").split(",")}
                clash = block & working
                assert not clash, (
                    f"{phase.id} {day.day} '{slot.title}' counts {clash} as a working set, "
                    f"and the morning block already runs it daily"
                )


def test_warmups_are_not_weekly_exposures():
    """A warm-up must never pay down a muscle deficit — the adaptive engine reads those
    counts, and leg swings tagged `quads` would credit a quad session nobody did."""
    rm = load_roadmap()
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                for ex_id in [*slot.warmup, *slot.cooldown]:
                    assert not rm.exercises[ex_id].muscles, (
                        f"{ex_id} carries muscles and is used as a warm-up in '{slot.title}'"
                    )


def test_every_strength_day_warms_up_and_cools_down():
    rm = load_roadmap()
    for phase in rm.phases:
        for day in phase.week:
            for slot in day.slots:
                if slot.kind != "strength":
                    continue
                assert slot.warmup, f"{phase.id} {day.day} '{slot.title}' has no warm-up"
                assert slot.cooldown, f"{phase.id} {day.day} '{slot.title}' has no cool-down"


def test_the_day_leaves_eight_hours_for_sleep():
    """Both ends are fixed, so this is arithmetic on two clock times."""
    shape = load_roadmap().day_shape
    wake_h, wake_m = (int(p) for p in shape.wake_default.split(":"))
    bed_h, bed_m = (int(p) for p in shape.bed_target.split(":"))
    sleep_hours = ((24 * 60) - (bed_h * 60 + bed_m) + (wake_h * 60 + wake_m)) / 60
    assert sleep_hours >= 8, f"only {sleep_hours:.1f} h between bedtime and wake"


def test_the_last_supplement_lands_before_bedtime():
    """Taking magnesium after the bedtime target would defeat the point of both."""
    shape = load_roadmap().day_shape
    for event in shape.events:
        if event.anchor == "bed" and event.kind in {"supplement", "meal"}:
            assert event.offset < 0, f"{event.id} is scheduled at or after lights out"


def test_day_event_ids_are_unique():
    ids = [e["id"] for e in build_plan()["dayShape"]["events"]]
    assert len(ids) == len(set(ids)), "duplicate day event id"


def test_every_scheduled_supplement_has_somewhere_to_land():
    """A supplement no event places is invisible on the phone but present in the plans."""
    rm = load_roadmap()
    events = rm.day_shape.events
    placed_slots = {e.slot for e in events if e.kind == "supplement" and e.slot}
    named = {e.ref for e in events if e.kind == "supplement" and e.ref}
    for supplement in rm.supplements:
        if supplement.standby:
            continue
        assert supplement.id in named or supplement.day_slot in placed_slots, (
            f"{supplement.id} ({supplement.day_slot}) is never placed"
        )


def test_clamps_are_well_formed():
    for event in build_plan()["dayShape"]["events"]:
        for field in ("earliest", "latest"):
            value = event[field]
            if not value:
                continue
            hour, _, minute = value.partition(":")
            assert hour.isdigit() and minute.isdigit(), f"{event['id']} {field}={value}"
            assert 0 <= int(hour) <= 24 and 0 <= int(minute) < 60, value
        if event["earliest"] and event["latest"]:
            assert event["earliest"] <= event["latest"], f"{event['id']} clamps invert"


def test_the_app_facing_key_sets_are_stable():
    """A renamed or dropped key breaks decoding in Swift, which no Python test would see."""
    plan = build_plan()
    assert plan["schemaVersion"] == 15
    assert set(plan) == {
        "schemaVersion",
        "generated",
        "phases",
        "exercises",
        "supplements",
        "nutrition",
        "dayShape",
        "body",
        "metrics",
        "equipment",
        "classes",
        "recovery",
        "monthly",
        "progressionPatterns",
        "groups",
    }
    # The metrics key set, not just the top level. Every block under it is optional in one
    # catalog or the other, so a dropped exporter line is invisible to a test that only checks
    # the outer shape - and null-because-absent and null-because-not-authored look identical
    # on the wire.
    assert set(plan["metrics"]) == {
        "baseline",
        "benchmarks",
        "scans",
        "rmr",
        "calibration",
        "compGoal",
    }
    assert set(plan["exercises"][0]) == {
        "id",
        "name",
        "muscles",
        "pattern",
        "gym",
        "home",
        "homeEquipment",
        "prehabFor",
        "notes",
        "loadGym",
        "loadHome",
        "progressionPattern",
        "ladder",
        "perDay",
        "perWeek",
        "group",
        "plannable",
        "caution",
        "advisories",
    }
    assert set(plan["dayShape"]) == {
        "wakeDefault",
        "bedTarget",
        "events",
        "work",
    }
    assert set(plan["dayShape"]["work"]) == {"commuteMinutes", "shifts"}
    assert set(plan["dayShape"]["events"][0]) == {
        "id",
        "kind",
        "anchor",
        "offset",
        "ref",
        "slot",
        "title",
        "exercises",
        "muscles",
        "days",
        "optional",
        "earliest",
        "latest",
        "gap",
        "avoidClass",
        "note",
    }
    assert set(plan["phases"][0]["week"][0]["slots"][0]) == {
        "kind",
        "title",
        "timeOfDay",
        "time",
        "detail",
        "optional",
        "muscles",
        "exerciseIds",
        "warmupIds",
        "cooldownIds",
        "countsAsTraining",
        "ref",
        "circuits",
    }
    assert set(plan["supplements"][0]) == {
        "id",
        "name",
        "dose",
        "timing",
        "solubility",
        "withFood",
        "frequency",
        "perWeek",
        "daySlot",
        "rationale",
        "owned",
        "standby",
        "portable",
        "evidence",
        "sources",
        "product",
        "take",
        "cautions",
        "provides",
        "course",
    }
    assert set(plan["nutrition"]["targets"]) == {
        "kcal",
        "proteinG",
        "carbsG",
        "fatG",
        "notes",
        "nutrients",
    }
    assert set(plan["nutrition"]["micronutrients"][0]) == {
        "id",
        "label",
        "unit",
        "target",
        "ceiling",
        "note",
    }


def test_every_monthly_event_references_a_real_modality():
    """A prose event can't be linked to its own timing rule, so the rule got restated."""
    from fitness_trainer.loader import load_modalities, load_monthly

    known = {m.id for m in load_modalities()}
    unknown = sorted(
        f"week {week.week}: {event.ref}"
        for week in load_monthly().weeks
        for event in week.events
        if event.ref not in known
    )
    assert unknown == [], f"monthly.yaml references modalities that don't exist: {unknown}"


def test_a_pinned_monthly_event_names_a_weekday():
    from fitness_trainer.loader import WEEKDAYS, load_monthly

    for week in load_monthly().weeks:
        for event in week.events:
            if event.day:
                assert event.day in WEEKDAYS, f"week {week.week}: '{event.day}'"


def test_a_pinned_monthly_event_does_not_share_a_title_with_a_day_yaml_routine():
    """LogStore.session(for:title:...) keys a SessionLog by date + title alone, with no
    regard for kind. A monthly event pinned to a day writes a `SessionLog` titled after its
    modality's name (`Modality.name`, via `DayPlanner`'s `monthly.<ref>` row); a day.yaml
    routine event (the morning mobility block, the cold plunge, meditation...) writes one
    titled `DayEvent.title`. If the two ever match, ticking either one on the phone
    resolves to the same row and clears the other's tick.

    cold_plunge is the live near-miss: recovery.yaml's `name: Cold Plunge` is an exact match
    for day.yaml's cold_plunge routine `title: "Cold Plunge"`. It's harmless today only
    because monthly.yaml never gives cold_plunge a `day:` - so this test enforces the
    invariant that keeps it harmless, and fails the moment someone pins it.
    """
    from fitness_trainer.loader import load_day_shape, load_modalities, load_monthly

    modalities_by_id = {m.id: m for m in load_modalities()}
    routine_titles = {event.title for event in load_day_shape().events if event.kind == "routine"}

    collisions = sorted(
        f"week {week.week}: '{event.ref}' ({modalities_by_id[event.ref].name}) pinned to "
        f"{event.day} shares a title with a day.yaml routine event"
        for week in load_monthly().weeks
        for event in week.events
        if event.day and modalities_by_id[event.ref].name in routine_titles
    )
    assert collisions == [], collisions


def test_the_periodic_layer_is_exported():
    """It was loaded and dropped: recovery and monthly never reached plan.json at all."""
    plan = build_plan()
    assert set(plan["recovery"][0]) == {
        "id",
        "name",
        "frequency",
        "timingRule",
        "caution",
    }
    week = plan["monthly"]["weeks"][0]
    assert set(week) == {"week", "focus", "events"}
    assert set(week["events"][0]) == {"ref", "day", "count", "note"}


def test_every_slot_ref_resolves_to_a_class():
    """A typo'd ref is a slot with no muscles, which heats nothing and credits nothing."""
    from fitness_trainer.loader import load_classes, load_phases

    known = {c.id for c in load_classes()}
    unknown = sorted(
        f"{phase.id}/{day.day}/{slot.title}: {slot.ref}"
        for phase in load_phases()
        for day in phase.week
        for slot in day.slots
        if slot.ref and slot.ref not in known
    )
    assert unknown == [], f"slots reference classes that don't exist: {unknown}"


def test_a_referencing_slot_inherits_the_class_muscles():
    """The point of the catalog: the muscle set is stated once, not per booking."""
    from fitness_trainer.loader import load_classes, load_phases

    by_id = {c.id for c in load_classes()}
    referencing = [
        slot for phase in load_phases() for day in phase.week for slot in day.slots if slot.ref
    ]
    assert referencing, "no slot references a class - the refactor didn't land"
    for slot in referencing:
        assert slot.ref in by_id
        if slot.kind == "class":
            assert slot.muscles, f"{slot.title}: ref resolved to no muscles"


def test_every_class_muscle_is_on_the_body_map():
    """Same rule the exercises already obey: an unknown muscle can't light up a shape."""
    from fitness_trainer.loader import load_body, load_classes

    body = load_body()
    known = {m for group in body.groups for m in group.members} | set(body.ignore)
    unknown = sorted(f"{c.id}:{m}" for c in load_classes() for m in c.muscles if m not in known)
    assert unknown == [], f"classes name muscles absent from body.yaml: {unknown}"


def test_classes_are_exported():
    plan = build_plan()
    assert plan["classes"], "the swap picker has nothing to offer"
    assert set(plan["classes"][0]) == {"id", "name", "room", "kind", "muscles", "note"}


def test_the_daily_stack_stays_under_every_upper_limit():
    """Three bottles each carrying a sensible amount of the same mineral is how people
    overdose without noticing. This is the arithmetic, run on every build."""
    from fitness_trainer.export import daily_nutrient_totals, nutrient_limits

    limits = nutrient_limits()
    totals = daily_nutrient_totals(load_roadmap().supplements)
    for nutrient, total in totals.items():
        limit = limits.get(nutrient)
        assert limit is not None, f"{nutrient} has no published limit recorded"
        assert total <= limit, f"{nutrient}: {total} exceeds the {limit} daily ceiling"


def test_every_nutrient_a_supplement_provides_is_in_the_catalog():
    """A supplement contributing something the micronutrient list has never heard of is a
    dose that stacks toward a ceiling nobody is checking — the exact failure the ceilings
    exist to catch, hidden by a typo in a key."""
    nutrition = load_roadmap().nutrition
    known = set(nutrition.micronutrients_by_id)
    for supplement in load_roadmap().supplements:
        for nutrient in supplement.provides:
            assert nutrient in known, (
                f"{supplement.id} provides '{nutrient}', which nutrition.yaml doesn't define"
            )


def test_planned_meals_carry_every_macro_not_just_protein():
    """A ticked planned meal contributes whatever the catalog knows about it. When that was
    only protein and kcal, a day made of ticks had three numbers the app had to call
    unknown, and the coach duly reported them as such."""
    for meal in load_roadmap().nutrition.templates:
        assert meal.carbs_g > 0, f"{meal.name} has no carbs"
        assert meal.fat_g > 0, f"{meal.name} has no fat"
        assert meal.calcium_mg > 0, f"{meal.name} has no calcium"


def test_a_weeks_meals_inherit_their_macros_from_the_template():
    """The week names a template and states protein and kcal; everything else is inherited,
    so the numbers live in one place and can't drift between the two blocks."""
    nutrition = load_roadmap().nutrition
    by_name = {meal.name: meal for meal in nutrition.templates}
    for meals in nutrition.week.values():
        for meal in meals:
            template = by_name[meal.name]
            assert meal.carbs_g == template.carbs_g
            assert meal.fat_g == template.fat_g
            assert meal.calcium_mg == template.calcium_mg


def test_a_week_row_naming_no_template_is_an_error_not_a_zero_calorie_meal():
    """Renaming a template used to be a silent failure. The week still pointed at the old
    name, every macro fell back to 0, and the day exported a planned meal worth no calories
    and no protein — which nothing downstream can tell from a genuinely empty meal.

    Found in the android repo while renaming a lunch; the bug was here too, identically.
    """
    from fitness_trainer.loader import _meal

    templates = {
        "Eggs + Oats": Meal(
            slot="breakfast",
            name="Eggs + Oats",
            items=[],
            protein_g=30,
            kcal=430,
            carbs_g=42,
            fat_g=17,
            calcium_mg=320,
        )
    }

    with pytest.raises(ValueError, match="names no template"):
        _meal({"slot": "breakfast", "name": "Eggs + Oats (renamed)"}, templates)

    # A row that states its own numbers needs no template and must still load.
    standalone = _meal(
        {"slot": "snack", "name": "One-off", "kcal": 200, "protein_g": 20},
        templates,
    )
    assert standalone.kcal == 200


def test_every_alternate_could_actually_be_offered():
    """An alternate is only reachable through the slot it names, so one naming a slot the
    week never uses is a recipe nothing can ever show. The loader rejects that; this pins it
    from the other side, against the built plan."""
    nutrition = load_roadmap().nutrition
    planned_slots = {meal.slot for meal in nutrition.templates}
    for meal in nutrition.alternates:
        assert meal.slot in planned_slots, f"'{meal.name}' is for an unreachable slot"


def test_an_alternate_lands_near_the_meal_it_would_replace():
    """A swap that costs 200 kcal silently breaks the day. Alternates are built to sit near
    the planned meals for their slot, so choosing one is a change of food rather than a change
    of budget."""
    nutrition = load_roadmap().nutrition
    for meal in nutrition.alternates:
        planned = [m.kcal for m in nutrition.templates if m.slot == meal.slot]
        low, high = min(planned), max(planned)
        assert low - 120 <= meal.kcal <= high + 120, (
            f"'{meal.name}' is {meal.kcal} kcal against planned {meal.slot}s of {low}-{high}"
        )


def test_alternates_carry_their_tags_and_keep_their_numbers():
    """`tags` and `method` are dropped unless `_meal` passes them through — which it didn't at
    first, and the export looked fine because every other field was right."""
    nutrition = load_roadmap().nutrition
    assert any(meal.tags for meal in nutrition.alternates), "no alternate carries a tag"
    for meal in nutrition.alternates:
        assert meal.kcal > 0 and meal.protein_g > 0, f"'{meal.name}' has no numbers"


def test_a_days_meals_land_near_the_macro_targets():
    """The meals are what hits the targets, so a split that doesn't add up means one or the
    other is wrong. Generous bounds: these are practical estimates, and veg days genuinely
    run higher in carbs."""
    nutrition = load_roadmap().nutrition
    targets = nutrition.targets
    for day, meals in nutrition.week.items():
        kcal = sum(m.kcal for m in meals)
        protein = sum(m.protein_g for m in meals)
        # The macro split should reconstruct the stated calories, or one of them is fiction.
        from_macros = sum(4 * m.protein_g + 4 * m.carbs_g + 9 * m.fat_g for m in meals)
        assert abs(from_macros - kcal) < 0.12 * kcal, (
            f"{day}: macros imply {from_macros} kcal but the meals claim {kcal}"
        )
        assert abs(kcal - targets.kcal) < 0.15 * targets.kcal, f"{day}: {kcal} kcal"
        assert protein >= 0.85 * targets.protein_g, f"{day}: {protein} g protein"


def test_scheduled_supplements_say_what_product_and_how_many():
    """A dose without the product it came from is unusable: 200 mg is one capsule of one
    brand and seven of another."""
    for supplement in load_roadmap().supplements:
        if supplement.standby:
            continue
        assert supplement.product, f"{supplement.id} doesn't say what the product is"
        assert supplement.take, f"{supplement.id} doesn't say how many to take"


def test_every_supplement_dose_has_a_source():
    """No number in this plan without something behind it."""
    for supplement in build_plan()["supplements"]:
        assert supplement["sources"], f"{supplement['id']} has no citation"
        assert supplement["evidence"] in {"strong", "moderate", "weak", "none"}
        for source in supplement["sources"]:
            assert "http" in source, f"{supplement['id']}: unlinked source"


def test_prehab_muscles_are_credited_somewhere():
    """Prehab is never dropped from a session, so it must be creditable when done."""
    rm = load_roadmap()
    for phase in rm.phases:
        targets = muscle_targets(phase, rm.exercises)
        for muscle in ("rotator_cuff", "lower_traps"):
            assert targets.get(muscle, 0) >= 1, f"{phase.id}: {muscle} can never be credited"


# Groups the example catalog keeps loggable but does not prescribe.
LIBRARY_ONLY = {"feet"}


def test_a_routine_may_carry_a_note_instead_of_exercises():
    """Loosened so a recovery modality doesn't have to pretend to be an exercise."""
    from fitness_trainer.loader import load_day_shape

    shape = load_day_shape()
    for event in shape.events:
        if event.kind != "routine":
            continue
        assert event.title, f"{event.id}: routine with no title"
        assert event.exercises or event.note, f"{event.id}: routine with neither"


def test_the_week_grid_no_longer_hardcodes_what_the_day_shape_owns():
    """The chips were the bug: prose in a renderer that no other consumer could see."""
    source = (
        Path(__file__).resolve().parents[1] / "src" / "fitness_trainer" / "calendar.py"
    ).read_text(encoding="utf-8")
    assert "Walk 8-10k steps" not in source
    assert "Meditate 10m" not in source
    assert "Cold plunge (opt)" not in source


def test_every_home_variant_only_needs_equipment_that_exists():
    """A home variant needing kit nobody owns is a session that can't be done.

    The `home:` prose is unparseable by design, so the tag list is what this checks. An
    untagged exercise is the failure this catches most often: it reads as "needs nothing".

    A movement with no home variant at all is exempt from the first half, and only one kind
    of entry may have none: `plannable: false`, the general gym work that can never be in a
    session and so can never block one. The loader enforces that pairing, so this test does
    not have to re-check it — but an untagged entry that *does* claim a home variant is still
    the silent failure it always was.
    """
    from fitness_trainer.loader import load_equipment, load_exercises

    owned = {e.id for e in load_equipment()}
    exercises = load_exercises()

    untagged = sorted(e.id for e in exercises.values() if e.home and not e.home_equipment)
    assert untagged == [], f"no home_equipment on {untagged}"

    unknown = sorted(
        f"{e.id}:{kit}" for e in exercises.values() for kit in e.home_equipment if kit not in owned
    )
    assert unknown == [], f"home variants need equipment that isn't owned: {unknown}"


def test_scans_are_sorted_by_date_and_weight_reconciles():
    """A scan's fat + lean/BMC should sum to its total weight within rounding, or the four
    numbers were transcribed wrong and every downstream reading inherits the error."""
    metrics = load_roadmap().metrics
    assert metrics.scans == sorted(metrics.scans, key=lambda s: s.date)
    for s in metrics.scans:
        assert abs((s.fat_lb + s.lean_bmc_lb) - s.weight_lb) <= 0.5, (
            f"{s.date}: fat {s.fat_lb} + lean/BMC {s.lean_bmc_lb} != weight {s.weight_lb}"
        )


def test_rmr_lean_matches_a_scan_on_the_same_date_when_one_exists():
    metrics = load_roadmap().metrics
    if metrics.rmr is None:
        return
    same_day = [s for s in metrics.scans if s.date == metrics.rmr.date]
    if same_day:
        assert metrics.rmr.lean_lb_at_test == same_day[0].lean_bmc_lb, (
            "rmr.lean_lb_at_test should match the same-day scan's lean_bmc_lb"
        )


def test_a_comp_goal_needs_a_scan_to_anchor_to(monkeypatch):
    """Same rule as the calibration above, for the same reason: the goal line is drawn forward
    from the newest scan, so with no scans there is nowhere to start it."""
    exercises = loader.load_exercises()
    raw = {**loader._read("metrics.yaml"), "scans": []}
    raw["comp_goal"] = {
        "target_fat_pct": 15.0,
        "fat_loss_lb_per_week": 0.75,
        "lean_gain_lb_per_week": 0.1,
    }
    monkeypatch.setattr(loader, "_read", lambda name: raw)
    with pytest.raises(ValueError, match="no scans"):
        loader.load_metrics(exercises=exercises)


def test_a_lean_gain_rate_a_deficit_cannot_produce_is_rejected(monkeypatch):
    """The bound that matters. A rate above 0.5 lb/week is beyond what a natural lifter adds
    in a surplus, let alone in the deficit this plan runs - and the failure is silent, since
    the chart still draws, just never met."""
    exercises = loader.load_exercises()
    raw = {**loader._read("metrics.yaml")}
    raw["scans"] = [
        {
            "date": "2020-01-01",
            "method": "dexa",
            "weight_lb": 100.0,
            "fat_lb": 25.0,
            "lean_bmc_lb": 75.0,
            "fat_pct": 25.0,
        }
    ]
    raw["comp_goal"] = {
        "target_fat_pct": 15.0,
        "fat_loss_lb_per_week": 0.75,
        "lean_gain_lb_per_week": 1.0,
    }
    monkeypatch.setattr(loader, "_read", lambda name: raw)
    with pytest.raises(ValueError, match="not a weekly rate a deficit produces"):
        loader.load_metrics(exercises=exercises)


def test_a_target_the_newest_scan_already_meets_is_rejected(monkeypatch):
    """A goal already met is not a goal: the shadow line draws flat above the real one and the
    countdown has no future date to name. Cheap to check, since the block already requires a
    scan - and the failure is otherwise silent, because the chart still renders."""
    exercises = loader.load_exercises()
    raw = {**loader._read("metrics.yaml")}
    raw["scans"] = [
        {
            "date": "2020-01-01",
            "method": "dexa",
            "weight_lb": 100.0,
            "fat_lb": 25.0,
            "lean_bmc_lb": 75.0,
            "fat_pct": 25.0,
        }
    ]
    raw["comp_goal"] = {
        "target_fat_pct": 30.0,
        "fat_loss_lb_per_week": 0.75,
        "lean_gain_lb_per_week": 0.1,
    }
    monkeypatch.setattr(loader, "_read", lambda name: raw)
    with pytest.raises(ValueError, match="already met"):
        loader.load_metrics(exercises=exercises)


def test_a_calibration_needs_a_scan_to_anchor_to(monkeypatch):
    """A drift rate projects the newest scan forward, so with no scans the block is inert -
    and an inert calibration reads on screen exactly like a working one.

    The constants injected here are synthetic and belong to neither catalog: this is a test of
    the loader's rule, and a real person's numbers would make it look like a test of a plan.
    """
    exercises = loader.load_exercises()
    raw = {**loader._read("metrics.yaml"), "scans": []}
    raw["calibration"] = {"weight_bias_lb": 1.0, "lean_drift_lb_per_day": 0.001}
    monkeypatch.setattr(loader, "_read", lambda name: raw)
    with pytest.raises(ValueError, match="no scans"):
        loader.load_metrics(exercises=exercises)


def test_a_lean_drift_must_be_a_daily_rate(monkeypatch):
    """The transcription this exists to catch: writing the scan-to-scan *total* where the
    per-day rate belongs. Invisible in YAML, and it multiplies the projected lean by the
    number of days since the scan - so it grows without limit rather than being merely wrong.
    """
    exercises = loader.load_exercises()
    raw = {**loader._read("metrics.yaml")}
    # A synthetic scan so this reaches the rate check rather than the anchor check above -
    # the bundled catalog differs between the two repos on whether it ships any.
    raw["scans"] = [
        {
            "date": "2020-01-01",
            "method": "dexa",
            "weight_lb": 100.0,
            "fat_lb": 25.0,
            "lean_bmc_lb": 75.0,
            "fat_pct": 25.0,
        }
    ]
    raw["calibration"] = {"weight_bias_lb": 1.0, "lean_drift_lb_per_day": 2.21}
    monkeypatch.setattr(loader, "_read", lambda name: raw)
    with pytest.raises(ValueError, match="not a daily rate"):
        loader.load_metrics(exercises=exercises)


def test_exercises_carry_advisories_on_the_wire():
    """Every key, always — Swift's synthesised Decodable has no defaults for absent keys."""
    plan = build_plan()
    assert plan["schemaVersion"] == 15
    for exercise in plan["exercises"]:
        assert "advisories" in exercise
        for advisory in exercise["advisories"]:
            assert set(advisory) == {
                "when",
                "threshold",
                "severity",
                "withinDays",
                "phases",
                "say",
            }


def test_every_phase_declares_a_deficit():
    """A phase with no deficit authored falls back to 0 (maintenance), which EnergyTarget
    treats as 'not authored' rather than 'aggressive cut' - silently defaulting to a real
    number here would be invisible from the catalog."""
    for phase in load_roadmap().phases:
        assert isinstance(phase.deficit_kcal, int)
        assert 0 <= phase.deficit_kcal <= 750, f"{phase.id}: {phase.deficit_kcal} kcal deficit"


def test_home_prose_never_names_gym_only_kit():
    """The tag list is what the equipment check reads, so a `home:` string that mentions a
    barbell while tagged `[bodyweight]` would pass it silently. This checks the prose itself."""
    from fitness_trainer.loader import load_exercises

    banned = re.compile(r"\b(barbell|kettlebell|KB|machine|cable)\b", re.I)
    offenders = sorted(e.id for e in load_exercises().values() if banned.search(e.home))
    assert offenders == [], f"home prose names gym-only kit: {offenders}"
