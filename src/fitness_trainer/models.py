"""Typed models for the roadmap data.

Plain dataclasses (stdlib only) so the project runs anywhere without native
wheels. Each model mirrors one shape in the YAML catalogs. Migrating to pydantic
later is mechanical: same field names, add validation.
"""

from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class Advisory:
    """One reason this movement might be wrong *today*, and the sentence that says so.

    Distinct from `Exercise.caution`, which is the permanent constraint — an old injury does not
    have good days. This one expires: it reads the day's signals and is silent when they are
    quiet. Two fields on purpose, the same separation `pattern` and `progression_pattern` have.

    `when` comes from a closed set the loader validates (`loader.ADVISORY_KINDS`). An
    unvalidated string an engine branches on drifts silently, and the failure is a condition
    that never fires rather than an error anyone sees.

    `say` is authored prose. The app never generates clinical wording, because the sentence a
    person reads about their own shoulder should have been written by someone.
    """

    when: str
    say: str
    # muscle_hot: recovery debt at or above this, on any muscle the exercise names. 0..1, and
    # read against the *engine's* clamped debt rather than the body map's graded value.
    threshold: float = 0.5
    # pain_recent: none | mild | sharp, compared against PainLog.severity.
    severity: str = "mild"
    # pain_recent: how far back a pain row still counts.
    within_days: int = 7
    # phase_in: the phase ids this fires in.
    phases: list[str] = field(default_factory=list)


@dataclass
class Exercise:
    """One movement, with a gym and a home variant so a session is never blocked."""

    id: str
    name: str
    muscles: list[str]
    pattern: str  # hinge | squat | push | pull | carry | core | calf | prehab | mobility
    gym: str  # how to do it in a gym
    home: str  # prose home variant; the kit it needs is in home_equipment
    prehab_for: list[str] = field(default_factory=list)
    # What the load actually is, per variant: weight | band | bodyweight.
    #
    # Per variant and not per exercise, because for most of the catalog it genuinely differs:
    # an RDL is a dumbbell in the gym and a band at home, and so are the row, the hip thrust
    # and the external rotation. Which one is in front of you decides what a set can even be
    # recorded as, so the app has to ask the question against the gym/home switch rather than
    # against the exercise.
    #
    # `weight` on both is the default because it is the common case and the one the set
    # logger was built for. Anything else is stated.
    load_gym: str = "weight"
    load_home: str = "weight"
    # Which owned kit the `home:` variant needs. Checked against equipment.yaml, because
    # `home:` is prose and a dumbbell hiding in it is invisible to everything else.
    home_equipment: list[str] = field(default_factory=list)
    # Whether anything may schedule or select this movement, as opposed to you choosing it.
    #
    # False is the general gym work — hack squat, dips, the stepper — which exists so a day
    # you felt like doing it can be recorded, not so the app can decide you should. It stays
    # out of `AdaptiveEngine`'s swap pool and out of every schedule slot (the loader enforces
    # the second), while the library still lists it, the ad-hoc picker still offers it, and a
    # logged set counts exactly as any other: deficit and heat read the log, not the plan.
    #
    # Pinning is deliberately unaffected. `SessionResolver.extraExercises` resolves pins
    # against the catalog and never consults the plan, so a pinned unplannable movement still
    # recurs on its slot. The human may pin what the engine may not pick.
    plannable: bool = True
    # Prose shown on the exercise wherever it is listed. Carries a clinician's exclusion or a
    # constraint that belongs to this person, e.g. a clinician's avoid list or an old injury.
    #
    # Authored once, not computed. The live version (conditions read against muscle heat,
    # phase, recent pain and cycle) is its own card; a future feature.
    caution: str = ""
    # Computed day-by-day constraints — see Advisory. Empty for almost everything, and never
    # a replacement for `caution`: one expires tomorrow, the other does not.
    advisories: list[Advisory] = field(default_factory=list)
    # Which library section this movement is filed under — see ExerciseGroup. A THIRD axis,
    # and display-only: nothing in the engine reads it. Empty only in a catalog that ships no
    # exercise_groups.yaml at all; where that file exists, the loader requires this.
    group: str = ""
    # Second, finer-grained axis from `pattern` — see ProgressionPattern's docstring.
    # Empty means this exercise doesn't participate in per-exercise ladder progression.
    progression_pattern: str = ""
    # Ordered easy -> hard exercise ids. The exercise's own id need not be index 0 — it can
    # sit in the middle of its own ladder. Empty means no ladder (behaves exactly as today).
    ladder: list[str] = field(default_factory=list)
    # How often a movement is *prescribed*, when a clinician prescribed it that way. 0 means
    # "whatever the week's template gives it", which is the case for the whole of this
    # catalog today — the fields exist so the two repos' pipelines stay one file.
    #
    # Frequencies, deliberately not sets and reps: set/rep schemes stay prose in `gym:`/`home:`
    # because nothing should parse them, but "5-6x a week" is a dose the weekly template cannot
    # express — a movement scheduled in two sessions is exposed twice, and rehab work is
    # sometimes prescribed daily. Stated here so the app can show what was prescribed next to
    # what the week actually offers.
    per_day: int = 0
    per_week: int = 0
    notes: str = ""


@dataclass
class ExerciseGroup:
    """One section of the exercise library, in the order the catalog declares it.

    Display only. `pattern` decides what the engine may swap in; this decides only which
    header a movement is listed under, which is why a wrong value here can mis-sort a list
    and can never change a session. Splitting `pattern` itself would have meant every
    hardcoded `pattern != "cardio"` filter in Swift and Kotlin having to enumerate the finer
    values it used to get for free.

    `label` exists so a section reads "Cuff, labrum & scapula" rather than `cuff_scapula`.
    """

    id: str
    label: str


@dataclass
class ProgressionPattern:
    """Shared advance/regress thresholds for a group of exercises.

    Distinct from `Exercise.pattern` (hinge/squat/push/...), which `AdaptiveEngine.rebuild`
    already reads to exclude cardio/mobility from the swap-in pool — a load-bearing use this
    must not disturb. This is a second, finer-grained axis for progression criteria only:
    `quad_isometric` and `cuff_isometric` both carry `pattern: prehab` today but need
    different advance rules (a held isometric has no rep count to check; a band rotation
    does), which is exactly what `pattern` can't express and this does.
    """

    id: str
    # Sessions at/above target before an advance is proposed. Always required.
    advance_sessions: int
    # Rep target a logged set must reach to count toward advance_sessions. None means the
    # pattern has no rep target to check — isometric holds, because SetLog has no duration
    # column and a 45 s wall sit therefore has no number to compare against.
    advance_min_reps: int | None = None
    # "none" | "mild" | "sharp" — reads against PainLog.severity. A session with pain above
    # this, on this exercise, blocks the advance.
    advance_max_pain: str = "mild"
    # Consecutive sessions logged below advance_min_reps before a regress is proposed.
    # None means this pattern has no rep-shortfall regress trigger (isometric holds again).
    regress_missed_sessions: int | None = None
    # Sessions carrying a PainLog worse than advance_max_pain before a regress is proposed.
    regress_painful_sessions: int = 1


@dataclass
class Equipment:
    """One piece of home kit that exists. See equipment.yaml for what counts."""

    id: str
    name: str


@dataclass
class CourseStep:
    """One stretch of a supplement course: this many doses, at this many a week."""

    doses: int
    per_week: int


@dataclass
class Supplement:
    id: str
    name: str
    dose: str
    timing: str  # human phrase, e.g. "before bed"
    solubility: str  # fat | water | n/a
    with_food: bool
    rationale: str
    frequency: str = "daily"  # daily | training_days | as_needed
    # waking | morning | pre_workout | around_training | post_workout | afternoon |
    # dinner | bedtime. Every value used here must be placeable by day.yaml - the loader
    # enforces that, since an unreachable slot means a supplement the phone never shows.
    day_slot: str = "morning"
    owned: bool = True  # False = recommended purchase
    # True = on the shelf as a stand-in for something else, never scheduled. The day
    # planner skips these, so they don't prompt a dose that shouldn't be stacked.
    standby: bool = False
    # Whether this can be taken away from home. Most pills travel; anything needing a
    # fridge, a blender or a specific meal does not. Read only when a late wake pushes a
    # dose past the moment the house has to be left: portable means "pack it", the rest is
    # skipped.
    portable: bool = True
    # Doses per week, for things that shouldn't be taken every day. 0 = every day the
    # frequency allows. The app spreads these across the week and catches up if one is
    # missed, so the target is weekly rather than a daily pass/fail.
    per_week: int = 0
    # How much weight the dose and timing carry: strong | moderate | weak | none.
    evidence: str = "weak"
    # Citations for this entry's dose, timing and interactions. The loader requires at
    # least one, so a number can't get into the plan without a source behind it.
    sources: list[str] = field(default_factory=list)
    # The actual product on the shelf, with its label amounts. Doses mean nothing without
    # it: "200 mg magnesium" is two capsules of one brand and seven of another.
    product: str = ""
    # How many capsules/scoops of *that* product make the dose above.
    take: str = ""
    # Interactions, ceilings and stop conditions worth reading before taking it.
    cautions: list[str] = field(default_factory=list)
    # Nutrient amounts one day's dose contributes, for the stack arithmetic. Keys are the
    # nutrients that appear in more than one product and therefore stack silently.
    provides: dict[str, float] = field(default_factory=dict)
    # A run of doses that steps down and then ends, for something meant to be tried rather
    # than taken for good. Steps are counted in doses *taken*, not in dates: the course
    # starts on the first tick and a missed week pauses it rather than spending it. Once the
    # last step's doses are in, it is never due again. Empty = no course.
    course: list[CourseStep] = field(default_factory=list)


@dataclass
class Meal:
    slot: str  # breakfast | lunch | dinner | snack
    name: str
    items: list[str]
    protein_g: int
    kcal: int
    # Carbs, fat and calcium belong to a planned meal as much as protein does. They were
    # absent for a while and the cost showed up on the phone: ticking a planned meal could
    # only contribute two of the five numbers, so a day made of ticks had three the app had
    # to call unknown. Estimates, like every figure in this catalog.
    carbs_g: int = 0
    fat_g: int = 0
    calcium_mg: int = 0
    # Alternates only. How to pick one when the planned meal doesn't appeal: quick, no-cook,
    # high-protein, vegetarian, dairy-free. Free-form on purpose — this is a filter for a
    # person deciding what to eat, not a taxonomy anything computes against.
    tags: list[str] = field(default_factory=list)
    # Alternates only, and optional: about half of these are assembly rather than cooking and
    # the `items` list is already the ingredients.
    method: str = ""


@dataclass
class NutritionTargets:
    """Energy and the three macronutrients. Nothing else belongs here.

    Calcium used to sit in this class, which is how it ended up being described to the coach
    as a macronutrient. Micronutrients are a separate list with their own units and their own
    ceilings — see ``Micronutrient``.
    """

    kcal: int
    protein_g: int
    carbs_g: int
    fat_g: int
    notes: str = ""


@dataclass
class Micronutrient:
    """One tracked micronutrient, and the range a day should land in.

    ``target`` is a floor to eat toward and ``ceiling`` a supplemental upper limit; most have
    one or the other rather than both. The id carries its unit as a suffix and matches the
    keys in a supplement's ``provides``, so a dose counts toward a limit without translation.
    """

    id: str
    label: str
    unit: str
    target: int | None = None
    ceiling: int | None = None
    note: str = ""


@dataclass
class Nutrition:
    targets: NutritionTargets
    templates: list[Meal]
    week: dict[str, list[Meal]]  # weekday -> meals
    swaps: dict[str, list[str]]  # category -> options
    micronutrients: list[Micronutrient] = field(default_factory=list)
    # Meals to reach for when the planned one doesn't appeal. Not part of the week — nothing
    # schedules these — so they credit nothing and displace nothing until one is chosen.
    #
    # A curated list rather than an AI lookup, deliberately: the macros are known because we
    # wrote them, so choosing one needs no network, no API key and no allowance. The photo
    # estimator stays the tool for food that *wasn't* planned; this is the opposite case.
    alternates: list[Meal] = field(default_factory=list)

    @property
    def micronutrients_by_id(self) -> dict[str, Micronutrient]:
        return {m.id: m for m in self.micronutrients}


@dataclass
class Modality:
    id: str
    name: str
    frequency: str
    timing_rule: str
    caution: str = ""


@dataclass
class StudioClass:
    """One class that could be attended, with its muscle set stated once.

    A booking's own properties - the time, whether it's optional - stay on the slot. This
    is what the class *is*, which doesn't change between Wednesday and Friday.
    """

    id: str
    name: str
    room: str
    kind: str  # class | mobility
    muscles: list[str] = field(default_factory=list)
    note: str = ""


@dataclass
class Circuit:
    """A named group of a slot's movements, run together.

    A *view* over the slot's exercise ids rather than a second list of them: ``detail`` stays
    the one place a slot's movements are written, and the loader refuses a circuit naming an id
    that isn't in it. Two lists of the same ids would drift, and the one the adaptive engine
    reads is ``detail``.

    Exists because a clinician can prescribe the work in circuits, and which movements run back
    to back is part of the prescription — three circuits of three is not the same session as
    nine movements in a row. This catalog authors none today; the field is here so the two
    repos' pipelines stay one file.
    """

    name: str
    exercises: list[str]
    # How many times through. 0 means the set/rep prose on each movement says it.
    rounds: int = 0
    note: str = ""


@dataclass
class SessionSlot:
    """One slot in the weekly template. Kind drives how it's rendered."""

    kind: str  # strength | class | mobility | rest | cardio
    time_of_day: str  # AM | midday | evening | anytime
    # Required on a plain slot; a `ref:` slot leaves it out and inherits the class name.
    title: str = ""
    detail: str = ""  # exercise ids (strength) or class type / free text
    optional: bool = False
    # "HH:MM" for a booked class, which the day planner pins. Empty means the slot floats
    # on the wake anchor and is placed around whatever is pinned.
    time: str = ""
    # Muscles this slot trains. Strength slots leave it empty and the loader fills it
    # from the exercise ids in `detail`; class slots must state it, since a class has
    # no exercise ids to derive from.
    muscles: list[str] = field(default_factory=list)
    # Exercise ids run before and after the working sets. Kept out of `detail` so they
    # never reach `muscles` - a warm-up is preparation, not a weekly exposure - and so the
    # adaptive engine, which only ever sees the working set list, can't drop or swap them.
    warmup: list[str] = field(default_factory=list)
    cooldown: list[str] = field(default_factory=list)
    # A classes.yaml id. When set, the title, muscles and detail are inherited from the
    # class rather than restated here - Active Yin - Hips was written out three times, each
    # copy free to drift from the others.
    ref: str = ""
    # How the movements group into circuits, when they do. Empty means the slot is a plain
    # ordered list, which is what this whole catalog is. Every id named here must also be in
    # `detail` — see Circuit.
    circuits: list[Circuit] = field(default_factory=list)


@dataclass
class DayTemplate:
    day: str  # Mon..Sun
    slots: list[SessionSlot]


@dataclass
class Phase:
    id: str  # phase0_july | phase1_gym
    name: str
    when: str
    summary: str
    week: list[DayTemplate]
    starts: str = ""  # ISO date the phase begins; runs until the next phase starts
    gym_open: bool = True  # False = home/class variants only
    # Room names this phase can actually book into. A `ref:` slot naming a class in a
    # room outside this list is a bug the loader must refuse to load, not a booking the
    # app would silently offer for a room access no longer covers.
    rooms: list[str] = field(default_factory=list)
    # Kcal below rest-day maintenance this phase targets, read by EnergyTarget. 0 means
    # "not authored" (maintenance), not "no deficit intended" - the fallback rather than a
    # decision, same as `Nutrition.targets` staying the fallback when there's no RMR.
    deficit_kcal: int = 0


@dataclass
class DayEvent:
    """One entry in the day shape, positioned relative to an anchor rather than a clock.

    Either ``ref`` (a single supplement id or a meal slot) or ``slot`` (every supplement
    in that day slot) says what the event covers. ``anchor`` is what ``offset`` counts
    from: the wake stamp, the bedtime target, or the day's first training session.
    """

    id: str
    kind: str  # supplement | meal | session | routine | winddown | sleep
    anchor: str  # wake | bed | class
    offset: int  # minutes from the anchor; negative for bed/class anchors
    ref: str = ""  # supplement id, or meal slot for kind: meal
    slot: str = ""  # supplement day_slot, when the event covers a whole slot
    # kind: routine only. A fixed list of exercise ids that happens every day whatever the
    # week's template says - the morning mobility block. Unlike a session it isn't a slot,
    # so it also runs on rest days, which is the point of it.
    title: str = ""
    exercises: list[str] = field(default_factory=list)
    # kind: routine only. What ticking this block warms, for the body map alone.
    #
    # Declared on the *event* rather than on its drills, and that placement is the whole
    # point. A warm-up drill must carry no `muscles:` — `muscle_targets` reads them and leg
    # swings tagged `quads` would credit a quad session nobody did — but the same block still
    # genuinely warms tissue, and the map showing nothing for work that was actually done is
    # its own kind of wrong. `muscle_targets` walks a phase's slots and never touches the day
    # shape, so a list here can never reach the weekly deficit.
    #
    # The heat it produces is scaled by `TrainingRecord.intensity`, which is 0.35 for
    # mobility: warm, not trained.
    muscles: list[str] = field(default_factory=list)
    # Weekdays this event happens on ("Mon".."Sun"). Empty means every day, which is what
    # everything else here is. The cold plunge is the reason this exists: its rule is that
    # it never follows strength work, and Tue/Thu are the non-lifting days in both phases.
    days: list[str] = field(default_factory=list)
    # Renders as an offer rather than an obligation, the way an optional slot does.
    optional: bool = False
    earliest: str = ""  # "HH:MM" clamp
    latest: str = ""  # "HH:MM" clamp
    gap: int = 0  # minutes of clear air required from other supplement events
    avoid_class: int = 0  # minutes a meal must finish before a pinned class starts
    note: str = ""


@dataclass
class WorkShift:
    """One weekday's shift, as clock times.

    Modelled rather than left in a comment because the app has to know when the house is
    left: on a late wake, the difference between "breakfast is at 09:20" and "breakfast is at
    09:20 and you left at 07:30" is the difference between a plan and a lie.
    """

    day: str  # Mon .. Sun
    start: str  # "08:00"
    end: str  # "16:00"


@dataclass
class Work:
    """The working week, and how long it takes to get there.

    ``commute_minutes`` is the buffer before ``start`` that the house has to be left by.
    Anything the plan would place after that has to be packed or skipped — it is not
    happening at home. Empty for a catalog with no fixed shift, which is this one.
    """

    commute_minutes: int = 0
    shifts: list[WorkShift] = field(default_factory=list)


@dataclass
class DayShape:
    """How a day is laid out once the wake time is known.

    Bedtime is a fixed clock time rather than a stretch of waking hours: consistent sleep
    timing is the thing worth protecting, and deriving it from the wake stamp let a late
    morning push the whole night later.
    """

    wake_default: str
    bed_target: str
    events: list[DayEvent]
    work: Work = field(default_factory=Work)


@dataclass
class MuscleGroup:
    """One shape on the body heatmap, covering one or more muscle names."""

    id: str
    name: str
    side: str  # front | back
    members: list[str]
    recovery_hours: int  # how long the group stays warm after being loaded
    # The coarser group this one rolls up into, for the readiness list. Empty means this
    # group *is* its own top level.
    #
    # The plate and the list want different granularities and that tension is what this
    # field resolves. Drawing four cuff muscles separately is the whole point of splitting
    # them — for someone rehabbing a shoulder, "rear delts are warm" is not a useful
    # reading. But a readiness list with four cuff rows in it is four rows saying
    # roughly the same thing, and that list is the screen's second job. So: the plate draws
    # every structure, the list rolls up to the parent, and the detail is on the tap-through.
    parent: str = ""


@dataclass
class BodyMap:
    groups: list[MuscleGroup]
    ignore: list[str]  # muscle names deliberately absent from the map


@dataclass
class Scan:
    """One DEXA whole-body scan. Four numbers, all in pounds except the percentage,
    transcribed by hand off the clinic's PDF — see `BodyCalibration` for how a scan and a
    same-day scale reading become a calibration anchor."""

    date: str  # ISO
    method: str  # "dexa"
    weight_lb: float
    fat_lb: float
    lean_bmc_lb: float
    fat_pct: float
    vat_g: int = 0
    bmd_total: float = 0.0
    bmd_t_score: float = 0.0


@dataclass
class Rmr:
    """A measured resting metabolic rate, indirect calorimetry. The single number
    `EnergyTarget` scales by lean-mass change instead of ever re-deriving from a formula."""

    kcal: int
    date: str  # ISO
    method: str
    weight_lb_at_test: float
    lean_lb_at_test: float
    non_exercise_factor: float


@dataclass
class Calibration:
    """Per-person constants that turn a scale reading into a body composition.

    Both are derived from this person's own paired DEXA/scale mornings, so a catalog with no
    scans has no calibration and the app makes no estimate rather than falling back to zeros
    or to someone else's numbers. ``weight_bias_lb`` is subtracted from a scale weight;
    ``lean_drift_lb_per_day`` projects the newest scan's lean mass forward. The scale's own
    body-fat reading is deliberately no part of either - see ``BodyComposition``."""

    weight_bias_lb: float
    lean_drift_lb_per_day: float


@dataclass
class CompGoal:
    """The composition target, and the weekly rates the app draws a goal line at.

    Rates, never dates. A target date is a fact about a calendar that goes stale the first
    week it is missed; a rate re-anchors on every new scan and stays true. The line is drawn
    forward from the *newest scan*, not from a scale reading — the scan is the only measured
    composition there is, and anchoring on an estimate would let the goal drift with the
    estimate it is meant to be judged against.

    ``lean_gain_lb_per_week`` is the number to be honest about: in a deficit it is small, and
    authoring a rate the body cannot hit makes a chart that reads as constant failure. The
    loader bounds both rates for exactly that reason.

    A catalog with no scans has no goal, the same rule ``Calibration`` follows."""

    target_fat_pct: float
    fat_loss_lb_per_week: float
    lean_gain_lb_per_week: float


@dataclass
class Benchmark:
    name: str
    target: str
    # Which catalog movements this benchmark is actually chasing. Prose names the movement
    # for a reader ("Romanian deadlift"); this names it for the engine, which is what lets
    # a time-boxed rebuild keep phase-critical work. Empty for a benchmark no single
    # movement trains - a dynamometer reading, a blood marker, body weight.
    exercise_ids: list[str] = field(default_factory=list)


@dataclass
class MonthGoal:
    span: str  # "M1-3"
    focus: str
    target: str


@dataclass
class Metrics:
    baseline: dict[str, str]
    month_goals: list[MonthGoal]
    benchmarks: list[Benchmark]
    scans: list[Scan] = field(default_factory=list)
    rmr: Rmr | None = None
    calibration: Calibration | None = None
    comp_goal: CompGoal | None = None


@dataclass
class MonthEvent:
    """One periodic recovery item in a month's week.

    ``ref`` points at a ``recovery.yaml`` modality rather than restating it. The events
    here were prose with the emoji baked in, which meant a modality's timing rule was
    written twice - once where it belongs and once in a sentence free to drift from it.

    ``day`` pins the item to a weekday when its timing rule wants one; without it the item
    is a count for the week, done when convenient.
    """

    ref: str
    day: str = ""
    count: int = 1
    note: str = ""


@dataclass
class MonthWeek:
    week: int
    focus: str
    events: list[MonthEvent]


@dataclass
class Monthly:
    weeks: list[MonthWeek]
    monthly: list[str]  # month-level checklist items


@dataclass
class Roadmap:
    """Everything, assembled from the catalog."""

    exercises: dict[str, Exercise]
    supplements: list[Supplement]
    nutrition: Nutrition
    modalities: list[Modality]
    phases: list[Phase]
    metrics: Metrics
    monthly: Monthly
    body: BodyMap
    day_shape: DayShape
    classes: list[StudioClass]
    # Empty until this catalog authors a progression_patterns.yaml. Absent is not an error:
    # an exercise with no pattern and no ladder behaves exactly as it did before the field
    # existed. (future feature)
    progression_patterns: dict[str, ProgressionPattern] = field(default_factory=dict)
    # Library sections, in declared order. Empty when the catalog ships no
    # exercise_groups.yaml — the library then falls back to grouping by `pattern`.
    exercise_groups: list[ExerciseGroup] = field(default_factory=list)
