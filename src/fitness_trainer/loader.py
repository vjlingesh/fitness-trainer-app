"""Load and validate the YAML catalogs into typed models."""

from __future__ import annotations

from pathlib import Path

import yaml

from .models import (
    Advisory,
    Benchmark,
    BodyMap,
    Calibration,
    Circuit,
    CompGoal,
    CourseStep,
    DayEvent,
    DayShape,
    DayTemplate,
    Equipment,
    Exercise,
    ExerciseGroup,
    Meal,
    Metrics,
    Micronutrient,
    Modality,
    MonthEvent,
    MonthGoal,
    Monthly,
    MonthWeek,
    MuscleGroup,
    Nutrition,
    NutritionTargets,
    Phase,
    ProgressionPattern,
    Rmr,
    Roadmap,
    Scan,
    SessionSlot,
    StudioClass,
    Supplement,
    Work,
    WorkShift,
)

CATALOG = Path(__file__).parent / "catalog"


def set_catalog(path: Path | str) -> Path:
    """Point every loader at a different catalog directory.

    Every load goes through ``_read``, so swapping the directory here is the whole mechanism —
    no loader function grows a parameter. The CLI calls this from ``--catalog``; anything that
    doesn't call it keeps reading the bundled catalog, which is what leaves the tests alone.

    The bundled example catalog is the default; `--catalog` points the exporter at your own.
    """
    global CATALOG
    CATALOG = Path(path)
    if not CATALOG.is_dir():
        raise SystemExit(f"catalog directory not found: {CATALOG}")
    return CATALOG


def _read(name: str):
    with open(CATALOG / name, encoding="utf-8") as f:
        return yaml.safe_load(f)


LOAD_TYPES = frozenset({"weight", "band", "bodyweight"})
# Which day-signal conditions an advisory may name. Closed for exactly the reason `PATTERNS`
# is: the Swift and Kotlin engines branch on these by hardcoded string, and a typo produces a
# condition that never fires rather than an error anyone sees.
ADVISORY_KINDS = frozenset({"muscle_hot", "pain_recent", "ladder_held", "phase_in", "cycle_heavy"})
# What `PainLog.severity` can be, on both platforms.
PAIN_SEVERITIES = frozenset({"none", "mild", "sharp"})
BANDS = frozenset({"loop_band", "flat_band"})
# Every movement pattern either catalog uses. Closed on purpose: `pattern` is the axis
# `AdaptiveEngine.rebuild` and the swap sheet branch on, by hardcoded string, in both Swift
# and Kotlin. A typo here doesn't raise — it produces an exercise that silently slips past
# `pattern != "cardio"` and lands in a swap pool it was never meant to be in.
#
# This is the guardrail `progression_pattern` already had (it is checked against its own
# catalog) and `pattern` never did. Both catalogs are clean today; this keeps them that way.
PATTERNS = frozenset(
    {
        "hinge",
        "squat",
        "push",
        "pull",
        "carry",
        "core",
        "calf",
        "cardio",
        "impact",
        "prehab",
        "isolation",
        "mobility",
        "warmup",
        "cooldown",
    }
)


def load_exercise_groups() -> list[ExerciseGroup]:
    """Library sections in declared order. Empty when the catalog ships no such file.

    Order is authored — the list is returned as written and never sorted, because the useful
    order (hinge, squat, ... then mobility and cardio last) is not the alphabetical one. Both
    apps read this order off the wire rather than each re-deriving it.
    """
    path = CATALOG / "exercise_groups.yaml"
    if not path.exists():
        return []
    with open(path, encoding="utf-8") as f:
        rows = yaml.safe_load(f) or []
    groups = [ExerciseGroup(**row) for row in rows]
    seen: set[str] = set()
    for g in groups:
        if g.id in seen:
            raise ValueError(f"exercise_groups.yaml: '{g.id}' is declared twice")
        seen.add(g.id)
    return groups


def _phase_ids() -> set[str] | None:
    """Phase ids, read straight off the schedule.

    Deliberately not `load_phases()`: that resolves exercises and classes, and calls
    `load_exercises()` when it isn't handed them — which is what wants this list. Reading the
    ids alone keeps the advisory check out of that cycle.

    None where the catalog has no `schedule.yaml` at all, which is every single-file test
    fixture. An advisory's `phases` then goes unchecked rather than failing against an empty
    set: the real catalog always has the file, so the check that matters still runs.
    """
    path = CATALOG / "schedule.yaml"
    if not path.exists():
        return None
    return {row["id"] for row in _read("schedule.yaml")}


def _check_advisories(ex: Exercise, phases: set[str] | None) -> None:
    """Every advisory names a known condition and carries a sentence to show for it."""
    where = f"exercises.yaml '{ex.id}'"
    for advisory in ex.advisories:
        if advisory.when not in ADVISORY_KINDS:
            raise ValueError(
                f"{where}: advisory '{advisory.when}' is not one of {sorted(ADVISORY_KINDS)}"
            )
        # An advisory with no prose is an advisory the app cannot show, and a silent condition
        # is worse than an absent one: the engine still discounts the exercise's score.
        if not advisory.say.strip():
            raise ValueError(f"{where}: advisory '{advisory.when}' states no say")
        if not 0 <= advisory.threshold <= 1:
            raise ValueError(f"{where}: advisory threshold {advisory.threshold} is not within 0..1")
        if advisory.severity not in PAIN_SEVERITIES:
            raise ValueError(
                f"{where}: advisory severity '{advisory.severity}' is not one of "
                f"{sorted(PAIN_SEVERITIES)}"
            )
        if advisory.within_days <= 0:
            raise ValueError(
                f"{where}: advisory within_days {advisory.within_days} is not positive"
            )
        if advisory.when == "phase_in" and not advisory.phases:
            raise ValueError(f"{where}: advisory phase_in names no phases")
        if phases is None:
            continue
        for phase_id in advisory.phases:
            if phase_id not in phases:
                raise ValueError(f"{where}: advisory names no phase '{phase_id}'")


def load_exercises() -> dict[str, Exercise]:
    groups = {g.id for g in load_exercise_groups()}
    phases = _phase_ids()
    out: dict[str, Exercise] = {}
    for row in _read("exercises.yaml"):
        row = dict(row)
        row["advisories"] = [Advisory(**a) for a in row.get("advisories", [])]
        ex = Exercise(**row)
        if ex.pattern not in PATTERNS:
            raise ValueError(
                f"exercises.yaml '{ex.id}': pattern '{ex.pattern}' is not one of {sorted(PATTERNS)}"
            )
        # Only once the catalog has declared groups at all. A catalog with no
        # exercise_groups.yaml behaves exactly as it did before this field existed; one that
        # has the file must file every movement, or the library silently drops it.
        if groups:
            if not ex.group:
                raise ValueError(f"exercises.yaml '{ex.id}': has no group")
            if ex.group not in groups:
                raise ValueError(
                    f"exercises.yaml '{ex.id}': group '{ex.group}' is not declared in "
                    f"exercise_groups.yaml"
                )
        for variant, value in (("load_gym", ex.load_gym), ("load_home", ex.load_home)):
            if value not in LOAD_TYPES:
                raise ValueError(
                    f"exercises.yaml '{ex.id}': {variant} '{value}' is not one of "
                    f"{sorted(LOAD_TYPES)}"
                )
        # A home variant is what keeps a session from ever being blocked, so a movement that
        # can be planned must have one. A movement that cannot be planned cannot block a
        # session either, and a home variant for a hack squat machine would be fiction.
        if ex.plannable and not ex.home:
            raise ValueError(f"exercises.yaml '{ex.id}': is plannable but states no home variant")
        # The equipment list and the load type are two statements about the same fact, and a
        # set logged against the wrong one is a set recorded in units the exercise does not
        # use. Tying them here means they cannot drift apart quietly: the failure otherwise is
        # a band exercise offering a kilogram stepper, which produces a number that looks fine
        # and means nothing.
        has_band = bool(BANDS & set(ex.home_equipment))
        if has_band and ex.load_home != "band":
            raise ValueError(
                f"exercises.yaml '{ex.id}': home_equipment names a band but load_home is "
                f"'{ex.load_home}'"
            )
        if ex.load_home == "band" and not has_band:
            raise ValueError(
                f"exercises.yaml '{ex.id}': load_home is 'band' but home_equipment names none"
            )
        # Same "two statements of one fact, tied so they cannot drift" rule as the band check
        # above. A ladder that doesn't contain its own id has no defined starting rung, and a
        # ladder with no pattern has no criteria to move along it — both are silent no-ops at
        # runtime rather than errors, which is the worst way for them to fail.
        if ex.ladder and ex.id not in ex.ladder:
            raise ValueError(
                f"exercises.yaml '{ex.id}': ladder {ex.ladder} does not contain its own id"
            )
        if ex.ladder and not ex.progression_pattern:
            raise ValueError(f"exercises.yaml '{ex.id}': has a ladder but no progression_pattern")
        _check_advisories(ex, phases)
        out[ex.id] = ex
    _check_ladders(out)
    return out


def _check_ladders(exercises: dict[str, Exercise]) -> None:
    """A ladder has exactly one anchor, and that anchor is the only stateful entity in it.

    Checked after the whole file is read, because a ladder legitimately names entries defined
    below it.

    **Only the anchor carries `ladder:`.** The other rungs are plain exercises. That is what
    gives a ladder one identity: the app stores the current rung against the anchor, and every
    rung id maps back to it. If two entries in the same ladder both declared one, each would
    track its own rung, they would disagree about which is current, and the ladder would never
    advance — the rung a set is logged against is the *substituted* one, not the anchor.
    """
    anchor_of: dict[str, str] = {}
    for ex in exercises.values():
        for rung in ex.ladder:
            if rung not in exercises:
                raise ValueError(
                    f"exercises.yaml '{ex.id}': ladder names '{rung}', which is not an exercise"
                )
            if rung == ex.id:
                continue
            if exercises[rung].ladder:
                raise ValueError(
                    f"exercises.yaml '{rung}': is a rung of '{ex.id}' and must not declare a "
                    f"ladder of its own — only the anchor does"
                )
            if rung in anchor_of and anchor_of[rung] != ex.id:
                raise ValueError(
                    f"exercises.yaml '{rung}': is a rung of both '{anchor_of[rung]}' and "
                    f"'{ex.id}'; a rung belongs to one ladder"
                )
            anchor_of[rung] = ex.id


def load_progression_patterns() -> dict[str, ProgressionPattern]:
    """Advance/regress criteria, keyed by id. Empty when the catalog ships no such file.

    A missing file is not an error: a catalog with no ladders has no reason to grow one, and
    empty means "no exercise progresses automatically", which is exactly what this plan did
    before the feature existed.
    """
    path = CATALOG / "progression_patterns.yaml"
    if not path.exists():
        return {}
    with open(path, encoding="utf-8") as f:
        rows = yaml.safe_load(f) or []
    return {row["id"]: ProgressionPattern(**row) for row in rows}


def _check_progression_patterns(
    exercises: dict[str, Exercise],
    patterns: dict[str, ProgressionPattern],
) -> None:
    """Every `progression_pattern` names a real entry in progression_patterns.yaml.

    Its own function rather than a loop inside ``load_roadmap`` because it is the one rule
    here that needs both files, and a rule that spans two files is the kind that rots
    quietly. An exercise pointing at a pattern that doesn't exist would simply never
    progress, and never say why.
    """
    for ex in exercises.values():
        if ex.progression_pattern and ex.progression_pattern not in patterns:
            raise ValueError(
                f"exercises.yaml '{ex.id}': progression_pattern "
                f"'{ex.progression_pattern}' is not in progression_patterns.yaml"
            )


def load_equipment() -> list[Equipment]:
    return [Equipment(**row) for row in _read("equipment.yaml")["owned"]]


def load_classes() -> list[StudioClass]:
    out: list[StudioClass] = []
    seen: set[str] = set()
    seen_names: set[str] = set()
    for row in _read("classes.yaml"):
        entry = StudioClass(**row)
        if entry.id in seen:
            raise ValueError(f"classes.yaml: duplicate id '{entry.id}'")
        if entry.name in seen_names:
            # Two entries sharing a name would put two rows in the swap picker that both
            # write the same SessionLog — LogStore.session keys it by (date, title) alone.
            raise ValueError(f"classes.yaml: duplicate name '{entry.name}'")
        if entry.kind not in ("class", "mobility"):
            raise ValueError(f"classes.yaml '{entry.id}': unknown kind '{entry.kind}'")
        seen.add(entry.id)
        seen_names.add(entry.name)
        out.append(entry)
    return out


EVIDENCE_GRADES = frozenset({"strong", "moderate", "weak", "none"})


def load_supplements() -> list[Supplement]:
    """Supplements, refusing any entry whose dose isn't traceable to a source.

    The grade and the citations are load-bearing, not decoration: a dose with nothing
    behind it is how "as labelled" and invented timings got into this file in the first
    place.
    """
    return [_supplement(row) for row in _read("supplements.yaml")]


def _supplement(row: dict) -> Supplement:
    supplement = Supplement(**row)
    supplement.rationale = supplement.rationale.strip()
    if supplement.evidence not in EVIDENCE_GRADES:
        raise ValueError(
            f"supplements.yaml '{supplement.id}': unknown evidence grade '{supplement.evidence}'"
        )
    if not supplement.sources:
        raise ValueError(f"supplements.yaml '{supplement.id}': needs at least one source")
    for source in supplement.sources:
        if "http" not in source:
            raise ValueError(
                f"supplements.yaml '{supplement.id}': source has no link — {source[:60]}"
            )
    supplement.course = [CourseStep(**step) for step in supplement.course]
    if supplement.course:
        # Two sources for one weekly number and the phone would pick one silently.
        if supplement.per_week:
            raise ValueError(f"supplements.yaml '{supplement.id}': has both per_week and a course")
        # Standby is never scheduled, so its course could never be ticked through.
        if supplement.standby:
            raise ValueError(f"supplements.yaml '{supplement.id}': a course cannot be standby")
    for step in supplement.course:
        if step.doses < 1:
            raise ValueError(
                f"supplements.yaml '{supplement.id}': a course step needs at least one dose"
            )
        if not 1 <= step.per_week <= 7:
            raise ValueError(
                f"supplements.yaml '{supplement.id}': course per_week {step.per_week} "
                f"is not between 1 and 7"
            )
    return supplement


MEAL_MACROS = ("protein_g", "kcal", "carbs_g", "fat_g", "calcium_mg")


def _meal(row: dict, templates: dict[str, Meal] | None = None) -> Meal:
    """One meal, inheriting anything it doesn't state from the template of the same name.

    The week's rows name a template and repeat its numbers, which was already two copies of
    every figure waiting to drift apart. Rather than write five more macros into each of
    thirty-five rows, a row now inherits whatever it leaves out — so the numbers live in the
    templates block and nowhere else, and a row can still override one deliberately.

    A row that names no known template must state its own numbers. Falling back to zero is
    what made renaming a template a silent failure: the week still pointed at the old name,
    every macro read 0, and the day exported as a planned meal worth no calories and no
    protein. Nothing downstream can tell that from a genuinely empty meal, so it has to fail
    here, where the name that went missing is still in hand.
    """
    template = (templates or {}).get(row["name"])
    if templates is not None and template is None and not any(k in row for k in MEAL_MACROS):
        raise ValueError(
            f"nutrition.yaml week: '{row['name']}' names no template and states no macros. "
            f"Known templates: {', '.join(sorted(templates))}",
        )

    def value(key: str) -> int:
        if key in row:
            return int(row[key])
        return int(getattr(template, key)) if template else 0

    return Meal(
        slot=row["slot"],
        name=row["name"],
        items=list(row.get("items", [])),
        protein_g=value("protein_g"),
        kcal=value("kcal"),
        carbs_g=value("carbs_g"),
        fat_g=value("fat_g"),
        calcium_mg=value("calcium_mg"),
        # Alternates only. Not inherited: a template has neither, and an alternate that names
        # a tag means it for itself.
        tags=list(row.get("tags", [])),
        method=row.get("method", ""),
    )


def load_nutrition() -> Nutrition:
    raw = _read("nutrition.yaml")
    targets = NutritionTargets(**raw["targets"])
    templates = [_meal(m) for m in raw["templates"]]
    by_name = {meal.name: meal for meal in templates}
    week = {day: [_meal(m, by_name) for m in meals] for day, meals in raw["week"].items()}
    micronutrients = [Micronutrient(**m) for m in raw.get("micronutrients", [])]
    # Alternates state their own numbers — they inherit from nothing, because there is no
    # template for "something else".
    alternates = [_meal(m) for m in raw.get("alternates", [])]
    for meal in alternates:
        if meal.slot not in {m.slot for m in templates}:
            raise ValueError(
                f"nutrition.yaml alternates: '{meal.name}' is for slot '{meal.slot}', which no "
                f"planned meal uses — it could never be offered"
            )
        if not meal.kcal:
            raise ValueError(f"nutrition.yaml alternates: '{meal.name}' states no calories")

    return Nutrition(
        targets=targets,
        templates=templates,
        week=week,
        swaps=raw["swaps"],
        micronutrients=micronutrients,
        alternates=alternates,
    )


def load_day_shape(
    supplements: list[Supplement] | None = None,
    nutrition: Nutrition | None = None,
    exercises: dict[str, Exercise] | None = None,
) -> DayShape:
    """The wake-anchored day layout, validated against the supplements and meals it names.

    Validation is deliberately strict in both directions. An event naming something that
    doesn't exist, *and* a supplement whose day slot no event places, both show up on the
    phone as a reminder that silently never fires — the hardest kind of bug to notice, and
    the reason a mistyped ``kind`` must fail here rather than turn an event inert.
    """
    raw = _read("day.yaml")
    supplements = supplements if supplements is not None else load_supplements()
    nutrition = nutrition if nutrition is not None else load_nutrition()
    exercises = exercises if exercises is not None else load_exercises()
    supplement_ids = {s.id for s in supplements}
    supplement_slots = {s.day_slot for s in supplements}
    meal_slots = {m.slot for m in nutrition.templates}

    events: list[DayEvent] = []
    seen_ids: set[str] = set()

    for row in raw["events"]:
        event = DayEvent(**row)
        where = f"day.yaml '{event.id}'"

        if event.id in seen_ids:
            raise ValueError(f"{where}: duplicate event id")
        seen_ids.add(event.id)

        if event.kind not in EVENT_KINDS:
            raise ValueError(f"{where}: unknown kind '{event.kind}'")
        if event.anchor not in EVENT_ANCHORS:
            raise ValueError(f"{where}: unknown anchor '{event.anchor}'")
        if abs(event.offset) > 24 * 60:
            raise ValueError(f"{where}: offset {event.offset} is more than a day")

        earliest = _minutes(event.earliest, where, "earliest")
        latest = _minutes(event.latest, where, "latest")
        if earliest is not None and latest is not None and earliest > latest:
            raise ValueError(f"{where}: earliest {event.earliest} is after latest {event.latest}")

        if event.kind == "supplement":
            if event.ref and event.slot:
                raise ValueError(f"{where}: set a ref or a slot, not both")
            if not event.ref and not event.slot:
                raise ValueError(f"{where}: needs a ref or a slot")
            if event.ref and event.ref not in supplement_ids:
                raise ValueError(f"{where}: no supplement '{event.ref}'")
            if event.slot and event.slot not in supplement_slots:
                raise ValueError(f"{where}: no supplement in slot '{event.slot}'")
        elif event.ref or event.slot:
            # Only supplement and meal events resolve a target; a stray ref on a session
            # or wind-down event is a copy-paste artefact, not a no-op.
            if not (event.kind == "meal" and event.ref):
                raise ValueError(f"{where}: kind '{event.kind}' takes no ref or slot")

        if event.kind == "routine":
            # A routine carries its own contents rather than pointing at the week's
            # template. Exercises *or* a note: meditation and the cold plunge are recovery
            # modalities, and putting them in exercises.yaml to satisfy a validator would
            # be the wrong catalog. Neither is still rejected - that's a blank row.
            if not event.title:
                raise ValueError(f"{where}: kind 'routine' needs a title")
            if not event.exercises and not event.note:
                raise ValueError(f"{where}: kind 'routine' needs exercises or a note")
            for ex_id in event.exercises:
                if ex_id not in exercises:
                    raise ValueError(f"{where}: no exercise '{ex_id}'")
        elif event.exercises or event.title or event.muscles:
            raise ValueError(f"{where}: kind '{event.kind}' takes no title or exercises")

        if event.muscles and event.kind != "routine":
            raise ValueError(f"{where}: only a routine declares muscles")
        if event.kind == "meal" and event.ref not in meal_slots:
            raise ValueError(f"{where}: no meal slot '{event.ref}'")
        if event.avoid_class and event.kind != "meal":
            raise ValueError(f"{where}: avoid_class only applies to meals")

        for day in event.days:
            if day not in WEEKDAYS:
                raise ValueError(f"{where}: '{day}' is not a weekday")

        events.append(event)

    _check_every_supplement_is_placed(supplements, events)

    wake = _minutes(str(raw["wake_default"]), "day.yaml", "wake_default")
    bed = _minutes(str(raw["bed_target"]), "day.yaml", "bed_target")
    if wake is None or bed is None or bed <= wake:
        raise ValueError("day.yaml: bed_target must be later in the day than wake_default")

    return DayShape(
        wake_default=str(raw["wake_default"]),
        bed_target=str(raw["bed_target"]),
        events=events,
        work=_load_work(raw.get("work") or {}),
    )


def _load_work(raw: dict) -> Work:
    """The working week, validated the same way the events are.

    Absent is fine and means "no fixed shift" — the planner then places the day the way it
    always did, which is what this catalog does. A malformed one is not: a shift that fails to
    parse would silently become no shift at all, and the whole point is that the app knows when
    the house has to be left.
    """
    commute = int(raw.get("commute_minutes", 0))
    if commute < 0:
        raise ValueError("day.yaml work: commute_minutes cannot be negative")

    shifts: list[WorkShift] = []
    for entry in raw.get("shifts") or []:
        day = str(entry.get("day", ""))
        if day not in WEEKDAYS:
            raise ValueError(f"day.yaml work: '{day}' is not a weekday")
        start = _minutes(str(entry.get("start", "")), "day.yaml work", f"{day} start")
        end = _minutes(str(entry.get("end", "")), "day.yaml work", f"{day} end")
        if start is None or end is None:
            raise ValueError(f"day.yaml work: {day} needs both start and end")
        if end <= start:
            raise ValueError(f"day.yaml work: {day} ends before it starts")
        if start - commute < 0:
            raise ValueError(
                f"day.yaml work: {day} starts at {entry['start']}, which is less than "
                f"the {commute} min commute after midnight"
            )
        shifts.append(WorkShift(day=day, start=str(entry["start"]), end=str(entry["end"])))

    seen = [s.day for s in shifts]
    if len(seen) != len(set(seen)):
        raise ValueError("day.yaml work: a weekday has more than one shift")
    return Work(commute_minutes=commute, shifts=shifts)


EVENT_KINDS = frozenset({"supplement", "meal", "session", "routine", "winddown", "sleep"})
EVENT_ANCHORS = frozenset({"wake", "bed", "class"})
WEEKDAYS = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")


def _minutes(value: str, where: str, field_name: str) -> int | None:
    """ "HH:MM" as minutes past midnight, or None when the field is unset."""
    if not value:
        return None
    parts = value.split(":")
    if len(parts) != 2 or not all(p.isdigit() for p in parts):
        raise ValueError(f"{where}: {field_name} '{value}' is not HH:MM")
    hour, minute = int(parts[0]), int(parts[1])
    if not (0 <= hour <= 24 and 0 <= minute < 60):
        raise ValueError(f"{where}: {field_name} '{value}' is not a real time")
    return hour * 60 + minute


def _check_every_supplement_is_placed(
    supplements: list[Supplement], events: list[DayEvent]
) -> None:
    """Every scheduled supplement must be reachable, by name or through its slot group.

    Without this, adding a second ``waking`` supplement leaves it in the catalog, in the
    plans, and absent from the phone. ``standby`` supplements are exempt by definition.
    """
    placed_slots = {e.slot for e in events if e.kind == "supplement" and e.slot}
    named = {e.ref for e in events if e.kind == "supplement" and e.ref}

    orphans = [
        s.id
        for s in supplements
        if not s.standby and s.id not in named and s.day_slot not in placed_slots
    ]
    if orphans:
        raise ValueError(
            f"day.yaml places no event for {sorted(orphans)} - they would never appear on the phone"
        )


def load_modalities() -> list[Modality]:
    return [Modality(**row) for row in _read("recovery.yaml")]


def exercise_ids(slot: SessionSlot, exercises: dict[str, Exercise]) -> list[str]:
    """The exercise ids named in a slot's ``detail``, in order.

    ``detail`` is free text for class and rest slots, so anything that isn't a known
    exercise id is ignored rather than treated as an error.
    """
    tokens = [t.strip() for t in slot.detail.replace("\n", " ").split(",")]
    return [t for t in tokens if t in exercises]


def _check_circuits(
    slot: SessionSlot,
    exercises: dict[str, Exercise],
    where: str,
) -> None:
    """Circuits group a slot's own movements; they never introduce new ones.

    ``detail`` stays the single list of what a session contains — it is what ``exercise_ids``
    reads, what the muscles are derived from and what the adaptive engine rebuilds. A circuit
    naming an id that isn't in ``detail`` would put a movement on the phone that credits
    nothing and cannot be logged, which is the silent half of the failure. A movement in
    ``detail`` and in no circuit is fine and stays a plain row.
    """
    if not slot.circuits:
        return
    known = exercise_ids(slot, exercises)
    seen: set[str] = set()
    for circuit in slot.circuits:
        if not circuit.exercises:
            raise ValueError(f"{where}: circuit '{circuit.name}' names no exercises")
        for ex_id in circuit.exercises:
            if ex_id not in known:
                raise ValueError(
                    f"{where}: circuit '{circuit.name}' names '{ex_id}', which is not in "
                    f"this slot's detail"
                )
            if ex_id in seen:
                raise ValueError(
                    f"{where}: '{ex_id}' appears in more than one circuit; a movement runs "
                    f"in one place"
                )
            seen.add(ex_id)


def load_phases(
    exercises: dict[str, Exercise] | None = None,
    classes: list[StudioClass] | None = None,
) -> list[Phase]:
    exercises = exercises if exercises is not None else load_exercises()
    classes = classes if classes is not None else load_classes()
    by_id = {c.id: c for c in classes}
    phases: list[Phase] = []
    for row in _read("schedule.yaml"):
        rooms = list(row.get("rooms", []))
        week = []
        for d in row["week"]:
            slots = []
            for raw in d["slots"]:
                raw = dict(raw)
                circuits = [Circuit(**c) for c in raw.pop("circuits", [])]
                slot = SessionSlot(**raw, circuits=circuits)
                where = f"schedule.yaml '{slot.title or slot.ref}'"
                _check_circuits(slot, exercises, where)

                if slot.ref:
                    entry = by_id.get(slot.ref)
                    if entry is None:
                        raise ValueError(f"{where}: no class '{slot.ref}'")
                    # The booking supplies the time and whether it's optional; the class
                    # supplies what it is. Anything the slot states wins, so a one-off
                    # override is still possible. `kind` is the one exception: it must
                    # agree with the class's own, or a `class` slot ref'd to a `mobility`
                    # class would credit a training exposure the class was never rated for.
                    if slot.kind != entry.kind:
                        raise ValueError(
                            f"{where}: kind '{slot.kind}' disagrees with class "
                            f"'{entry.id}' ({entry.kind})"
                        )
                    if entry.room not in rooms:
                        raise ValueError(
                            f"{where}: class '{entry.id}' is in room '{entry.room}', which "
                            f"phase '{row['id']}' cannot access ({rooms})"
                        )
                    slot.title = slot.title or entry.name
                    slot.muscles = slot.muscles or list(entry.muscles)
                    if not slot.detail:
                        slot.detail = " ".join(p for p in (entry.room + ".", entry.note) if p)

                if slot.time:
                    # A malformed time would pin the class at midnight on the phone, which
                    # reads as a planner bug rather than the data typo it is.
                    _minutes(slot.time, where, "time")
                for ex_id in [*slot.warmup, *slot.cooldown]:
                    # `detail` tolerates free text, so unknown ids there are ignored. These
                    # two lists are ids only, and a typo would silently empty the block.
                    if ex_id not in exercises:
                        raise ValueError(f"{where}: no exercise '{ex_id}' in warmup/cooldown")
                # A slot naming an unplannable movement is the plan prescribing exactly what
                # `AdaptiveEngine` is forbidden to select — two statements of one fact,
                # disagreeing. Silent otherwise: the slot renders and the engine simply never
                # offers it back once swapped out.
                for ex_id in [*exercise_ids(slot, exercises), *slot.warmup, *slot.cooldown]:
                    if not exercises[ex_id].plannable:
                        raise ValueError(
                            f"{where}: names '{ex_id}', which is plannable: false and so may "
                            f"only be logged ad hoc, never scheduled"
                        )
                if not slot.muscles:
                    # Derive from the exercises named in `detail`. Class slots have no
                    # ids to derive from and must declare `muscles:` in the YAML.
                    seen: list[str] = []
                    for ex_id in exercise_ids(slot, exercises):
                        for m in exercises[ex_id].muscles:
                            if m not in seen:
                                seen.append(m)
                    slot.muscles = seen
                slots.append(slot)
            week.append(DayTemplate(day=d["day"], slots=slots))
        phases.append(
            Phase(
                id=row["id"],
                name=row["name"],
                when=row["when"],
                summary=row["summary"].strip(),
                week=week,
                starts=str(row.get("starts", "")),
                gym_open=bool(row.get("gym_open", True)),
                rooms=rooms,
                deficit_kcal=int(row.get("deficit_kcal", 0)),
            )
        )
    return phases


def load_body() -> BodyMap:
    raw = _read("body.yaml")
    return BodyMap(
        groups=[MuscleGroup(**g) for g in raw["groups"]],
        ignore=list(raw.get("ignore", [])),
    )


def load_metrics(exercises: dict[str, Exercise] | None = None) -> Metrics:
    """Baseline, month goals, and benchmarks.

    ``exercise_ids`` on a benchmark is checked here rather than at export, because a typo
    would otherwise be silent: the benchmark still renders, and the engine simply never
    protects the movement the author meant to protect.
    """
    raw = _read("metrics.yaml")
    exercises = exercises if exercises is not None else load_exercises()
    benchmarks: list[Benchmark] = []
    for b in raw["benchmarks"]:
        bench = Benchmark(**b)
        where = f"metrics.yaml '{bench.name}'"
        for ex_id in bench.exercise_ids:
            if ex_id not in exercises:
                raise ValueError(f"{where}: no exercise '{ex_id}' in the catalog")
            # Protecting a movement `AdaptiveEngine` may never select is two statements of
            # one fact, disagreeing - the same reasoning as the schedule-slot check above.
            if not exercises[ex_id].plannable:
                raise ValueError(
                    f"{where}: names '{ex_id}', which is plannable: false and so may "
                    f"never be selected, let alone protected"
                )
        benchmarks.append(bench)

    scans = sorted((Scan(**s) for s in raw.get("scans", [])), key=lambda s: s.date)
    for s in scans:
        if abs((s.fat_lb + s.lean_bmc_lb) - s.weight_lb) > 0.5:
            raise ValueError(
                f"metrics.yaml scan {s.date}: fat {s.fat_lb} + lean/BMC {s.lean_bmc_lb} "
                f"doesn't reconcile with weight {s.weight_lb}"
            )

    rmr_raw = raw.get("rmr")
    rmr = Rmr(**rmr_raw) if rmr_raw else None
    if rmr is not None:
        same_day = [s for s in scans if s.date == rmr.date]
        if same_day and rmr.lean_lb_at_test != same_day[0].lean_bmc_lb:
            raise ValueError(
                f"metrics.yaml rmr {rmr.date}: lean_lb_at_test "
                f"{rmr.lean_lb_at_test} disagrees with that date's scan "
                f"({same_day[0].lean_bmc_lb})"
            )

    calib_raw = raw.get("calibration")
    calibration = Calibration(**calib_raw) if calib_raw else None
    if calibration is not None:
        # The lean drift projects the *newest scan* forward, so with no scan there is nothing
        # to project from and every field in the block is inert. Failing here is the point:
        # a calibration authored against no scan reads like a working estimate and is not one.
        if not scans:
            raise ValueError(
                "metrics.yaml calibration: no scans for it to anchor to - a drift rate needs "
                "a scan to project forward from"
            )
        # 0.1 lb/day is 0.7 lb of lean a week, far past anything a real trend produces. The
        # bound catches the transcription that writes a scan-to-scan *total* where the daily
        # rate belongs - silent otherwise, and unbounded as the days since the scan grow.
        if abs(calibration.lean_drift_lb_per_day) > 0.1:
            raise ValueError(
                f"metrics.yaml calibration: lean_drift_lb_per_day "
                f"{calibration.lean_drift_lb_per_day} is not a daily rate"
            )

    goal_raw = raw.get("comp_goal")
    comp_goal = CompGoal(**goal_raw) if goal_raw else None
    if comp_goal is not None:
        # Same rule the calibration follows, for the same reason: the goal line is drawn
        # forward from the newest scan, so with no scan there is no place to start it and
        # every field in the block is inert.
        if not scans:
            raise ValueError(
                "metrics.yaml comp_goal: no scans for it to anchor to - a goal line is drawn "
                "forward from the newest scan"
            )
        if not 3 <= comp_goal.target_fat_pct <= 40:
            raise ValueError(
                f"metrics.yaml comp_goal: target_fat_pct {comp_goal.target_fat_pct} is not a "
                f"body-fat percentage"
            )
        # Weekly rates, and both bounds are clinical rather than arithmetic. Above 2 lb of fat
        # a week the deficit is eating lean mass; above 0.5 lb of lean a week is beyond what a
        # trained natural lifter adds in a surplus, let alone in the deficit this plan runs.
        # A rate the body cannot hit does not motivate - it draws a line that is never met.
        if not 0 < comp_goal.fat_loss_lb_per_week <= 2:
            raise ValueError(
                f"metrics.yaml comp_goal: fat_loss_lb_per_week "
                f"{comp_goal.fat_loss_lb_per_week} is not a weekly rate"
            )
        # A target already met by the anchoring scan is not a target: the goal line draws flat
        # above the real one and the countdown has no future date to name. Free to check here,
        # since the block already requires a scan to exist.
        newest = max(scans, key=lambda s: s.date)
        if comp_goal.target_fat_pct >= newest.fat_pct:
            raise ValueError(
                f"metrics.yaml comp_goal: target_fat_pct {comp_goal.target_fat_pct} is at or "
                f"above the {newest.date} scan's {newest.fat_pct} - already met"
            )
        if not 0 <= comp_goal.lean_gain_lb_per_week <= 0.5:
            raise ValueError(
                f"metrics.yaml comp_goal: lean_gain_lb_per_week "
                f"{comp_goal.lean_gain_lb_per_week} is not a weekly rate a deficit produces"
            )

    return Metrics(
        baseline=raw["baseline"],
        month_goals=[MonthGoal(**g) for g in raw["month_goals"]],
        benchmarks=benchmarks,
        scans=scans,
        rmr=rmr,
        calibration=calibration,
        comp_goal=comp_goal,
    )


def load_monthly(modalities: list[Modality] | None = None) -> Monthly:
    """The periodic layer, validated against the modalities it names.

    An unresolvable ref is a recovery item that renders as a blank row and is never
    prompted - the same silent failure a mistyped supplement id would be.
    """
    raw = _read("monthly.yaml")
    modalities = modalities if modalities is not None else load_modalities()
    known = {m.id for m in modalities}

    weeks: list[MonthWeek] = []
    for w in raw["weeks"]:
        events: list[MonthEvent] = []
        for row in w["events"]:
            event = MonthEvent(**row)
            where = f"monthly.yaml week {w['week']}"
            if event.ref not in known:
                raise ValueError(f"{where}: no modality '{event.ref}'")
            if event.day and event.day not in WEEKDAYS:
                raise ValueError(f"{where}: '{event.day}' is not a weekday")
            if event.count < 1:
                raise ValueError(f"{where} '{event.ref}': count must be at least 1")
            events.append(event)
        weeks.append(MonthWeek(week=int(w["week"]), focus=w["focus"], events=events))

    return Monthly(weeks=weeks, monthly=list(raw["monthly"]))


def load_roadmap() -> Roadmap:
    exercises = load_exercises()
    supplements = load_supplements()
    nutrition = load_nutrition()
    classes = load_classes()
    modalities = load_modalities()
    progression_patterns = load_progression_patterns()
    _check_progression_patterns(exercises, progression_patterns)
    return Roadmap(
        exercises=exercises,
        supplements=supplements,
        nutrition=nutrition,
        modalities=modalities,
        phases=load_phases(exercises, classes),
        metrics=load_metrics(),
        monthly=load_monthly(modalities),
        body=load_body(),
        day_shape=load_day_shape(supplements, nutrition, exercises),
        classes=classes,
        progression_patterns=progression_patterns,
        exercise_groups=load_exercise_groups(),
    )
