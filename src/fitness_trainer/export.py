"""Export the catalog as ``plan.json`` for the iOS app.

The app bundles this file and treats it as read-only. It never writes back; the phone
owns logs and clock times, the YAML owns plan intent. Run ``plan export`` after editing
any catalog file, then rebuild the app in Xcode.

Weekly muscle targets are counted in *exposures* (how many slots in a normal week train
a group), not in sets — the YAML records set/rep schemes as prose ("3-4 x 6-8"), which
is not a number anything should try to parse.
"""

from __future__ import annotations

import json
from datetime import date
from pathlib import Path

from .loader import exercise_ids, load_equipment, load_roadmap
from .models import Phase, Roadmap

# A PER-REPO COUNTER, not an identifier shared with the droid repo. This repo went 7 -> 8 for
# exercise groups and 8 -> 9 for `plannable`/`caution`; droid went 7 -> 8 for circuits, 8 -> 9
# for groups and 9 -> 10 for the same two fields, and this repo went 9 -> 10 for exercise
# advisories; 11 -> 12 here is the circuit/dose/portable/work block droid already carried
# (FT-028), which is why the two counters happen to read 12 today. A coincidence, not a
# contract. Same features, different numbers, free to diverge again. They are not meant to
# line up and reconciling them would be wrong — what must stay in step is the shape of the
# keys both apps read. 12 -> 13 here is `metrics.calibration`, the per-person body-comp
# constants; droid bumped for the same block, so the two still coincide.
# 13 -> 14 is `metrics.compGoal`, the composition target and its weekly rates; droid
# bumped for the same block again. 14 -> 15 is `Supplement.course`, a tapering run of doses.
SCHEMA_VERSION = 15


# Published daily ceilings for the nutrients that appear in more than one product here, and
# therefore stack without anyone noticing. Supplemental limits, not total-diet ones.
#   magnesium   350 mg — NIH ODS, diarrhoea as the critical effect
#   vitamin D  4000 IU — NIH ODS tolerable upper intake level
#   B6          100 mg — NIH ODS; neuropathy reported lower when stacking products
#   zinc         40 mg — NIH ODS
#   vitamin K2      no UL — the FNB set none; toxicity isn't established at supplement
#                   doses. Recorded rather than omitted so the absence is deliberate.
def nutrient_limits(nutrition=None) -> dict[str, float]:
    """Supplemental upper limits, read from the catalog rather than kept here.

    These lived in this module as a literal, which put a safety ceiling in a generator
    instead of in the source of truth everything else is read from — and left the app with
    no way to know a limit existed. A micronutrient with no ceiling is unlimited rather than
    absent: vitamin K2 has no established UL, and recording that is the point.
    """
    from .loader import load_nutrition

    nutrition = nutrition if nutrition is not None else load_nutrition()
    return {
        micro.id: float(micro.ceiling) if micro.ceiling is not None else float("inf")
        for micro in nutrition.micronutrients
    }


def daily_nutrient_totals(supplements) -> dict[str, float]:
    """What a full day of the *scheduled* supplements adds up to, nutrient by nutrient.

    Standby items are excluded because they aren't taken; their `provides` is empty for the
    same reason. This is the arithmetic that catches three bottles each contributing a
    reasonable-looking amount of the same mineral.
    """
    totals: dict[str, float] = {}
    for supplement in supplements:
        if supplement.standby or supplement.frequency != "daily":
            continue
        for nutrient, amount in supplement.provides.items():
            totals[nutrient] = totals.get(nutrient, 0.0) + float(amount)
    return totals


# Slot kinds that count as training a muscle group. Rest slots and booked mobility classes
# are still shown and still tickable in the app; they just don't pay down a muscle deficit.
TRAINING_KINDS = ("strength", "class")


def credits_exposure(slot, exercises: dict) -> bool:
    """Whether finishing this slot should credit its muscles.

    Strength and class slots always do. A *mobility* slot counts only when it names actual
    exercise ids — banded prehab is loaded work for the rotator cuff and lower traps, and
    without this shoulder prehab could never show as a deficit or be credited when done,
    which is the one thing the plan says must never be dropped. A Yin class names no
    exercises and stays recovery.

    This must test exercise ids, not ``bool(slot.muscles)``. Those two used to coincide —
    a mobility slot only ever had muscles because they were derived from the exercise ids in
    `detail` — but a `ref:` class slot now carries muscles straight from `classes.yaml`
    without naming a single exercise id, so `bool(slot.muscles)` alone would count every Yin
    class as a training dose.
    """
    if slot.kind in TRAINING_KINDS:
        return True
    return slot.kind == "mobility" and bool(exercise_ids(slot, exercises))


def muscle_targets(phase: Phase, exercises: dict) -> dict[str, int]:
    """Muscle -> exposures in one complete week of this phase's template.

    Optional slots count. Missing an optional slot therefore shows up as a small
    deficit rather than being invisible, which is the intent: they exist to be done.
    """
    counts: dict[str, int] = {}
    for day in phase.week:
        for slot in day.slots:
            if not credits_exposure(slot, exercises):
                continue
            for muscle in slot.muscles:
                counts[muscle] = counts.get(muscle, 0) + 1
    return dict(sorted(counts.items()))


def _slot(slot, rm: Roadmap) -> dict:
    return {
        "kind": slot.kind,
        "title": slot.title,
        "timeOfDay": slot.time_of_day,
        "time": slot.time,
        "detail": slot.detail,
        "optional": slot.optional,
        "muscles": slot.muscles,
        "exerciseIds": exercise_ids(slot, rm.exercises),
        "warmupIds": slot.warmup,
        "cooldownIds": slot.cooldown,
        # Wire key stays "countsAsTraining" — schemaVersion 5 is pinned to it.
        "countsAsTraining": credits_exposure(slot, rm.exercises),
        "ref": slot.ref,
        # How the movements group, when a clinician prescribed them in circuits. A view over
        # `exerciseIds` rather than a second copy of them — see models.Circuit. Always empty
        # for this catalog; written anyway so both exporters emit the same shape.
        "circuits": [
            {
                "name": c.name,
                "exerciseIds": c.exercises,
                "rounds": c.rounds,
                "note": c.note,
            }
            for c in slot.circuits
        ],
    }


def _phase(phase: Phase, rm: Roadmap) -> dict:
    return {
        "id": phase.id,
        "name": phase.name,
        "when": phase.when,
        "startsOn": phase.starts,
        "gymOpen": phase.gym_open,
        "rooms": phase.rooms,
        "deficitKcal": phase.deficit_kcal,
        "summary": phase.summary,
        "week": [{"day": d.day, "slots": [_slot(s, rm) for s in d.slots]} for d in phase.week],
        "muscleTargets": muscle_targets(phase, rm.exercises),
    }


def _meal(meal) -> dict:
    """One planned meal, with everything it contributes.

    `proteinG` and `kcal` stay at the top level where they have always been; the rest arrive
    under `nutrients` so the app can read a meal, a logged estimate and a daily target
    through one shape. Micronutrients are keyed by the same ids a supplement's `provides`
    uses, which is what lets food and pills be added together.
    """
    return {
        "slot": meal.slot,
        "name": meal.name,
        "items": meal.items,
        # Empty for a planned meal; alternates are the only thing that carries them.
        "tags": meal.tags,
        "method": " ".join(meal.method.split()),
        "proteinG": meal.protein_g,
        "kcal": meal.kcal,
        "nutrients": {
            "kcal": meal.kcal,
            "macros": {
                "protein": meal.protein_g,
                "carbs": meal.carbs_g,
                "fat": meal.fat_g,
            },
            "micros": {"calcium_mg": meal.calcium_mg},
        },
    }


def build_plan(rm: Roadmap | None = None) -> dict:
    rm = rm or load_roadmap()
    n = rm.nutrition
    return {
        "schemaVersion": SCHEMA_VERSION,
        "generated": date.today().isoformat(),
        "phases": [_phase(p, rm) for p in rm.phases],
        "exercises": [
            {
                "id": e.id,
                "name": e.name,
                "muscles": e.muscles,
                "pattern": e.pattern,
                "group": e.group,
                "plannable": e.plannable,
                "caution": e.caution,
                # Every key on every advisory, always. Swift's synthesised `Decodable` does
                # not fall back to a property's default for an absent key, so a partially
                # written advisory is one the ios app fails to decode at all.
                "advisories": [
                    {
                        "when": a.when,
                        "threshold": a.threshold,
                        "severity": a.severity,
                        "withinDays": a.within_days,
                        "phases": a.phases,
                        "say": a.say,
                    }
                    for a in e.advisories
                ],
                "gym": e.gym,
                "home": e.home,
                "prehabFor": e.prehab_for,
                "loadGym": e.load_gym,
                "loadHome": e.load_home,
                "homeEquipment": e.home_equipment,
                "progressionPattern": e.progression_pattern,
                "ladder": e.ladder,
                # The prescribed dose, where one was prescribed. 0 = whatever the week gives.
                "perDay": e.per_day,
                "perWeek": e.per_week,
                "notes": e.notes,
            }
            for e in rm.exercises.values()
        ],
        # Library sections, in the order exercise_groups.yaml declares them. The ORDER is the
        # payload: the app iterates this array rather than sorting group ids, so the authored
        # training order survives to the screen and Swift and Kotlin don't each re-derive it.
        "groups": [{"id": g.id, "label": g.label} for g in rm.exercise_groups],
        # Advance/regress criteria for the per-exercise ladders. Empty until this catalog
        # ships a progression_patterns.yaml.
        "progressionPatterns": [
            {
                "id": p.id,
                "advanceSessions": p.advance_sessions,
                "advanceMinReps": p.advance_min_reps,
                "advanceMaxPain": p.advance_max_pain,
                "regressMissedSessions": p.regress_missed_sessions,
                "regressPainfulSessions": p.regress_painful_sessions,
            }
            for p in rm.progression_patterns.values()
        ],
        # What's in the flat. The app doesn't filter on it yet; it's exported so the
        # constraint travels with the plan rather than living only in a test.
        "equipment": [{"id": e.id, "name": e.name} for e in load_equipment()],
        # Every class that could be attended. The app's swap picker reads this, which is
        # what makes a swapped class carry the right muscles into the body map.
        "classes": [
            {
                "id": c.id,
                "name": c.name,
                "room": c.room,
                "kind": c.kind,
                "muscles": c.muscles,
                "note": c.note,
            }
            for c in rm.classes
        ],
        "supplements": [
            {
                "id": s.id,
                "name": s.name,
                "dose": s.dose,
                "timing": s.timing,
                "solubility": s.solubility,
                "withFood": s.with_food,
                "frequency": s.frequency,
                "perWeek": s.per_week,
                "daySlot": s.day_slot,
                "rationale": s.rationale,
                "owned": s.owned,
                "standby": s.standby,
                "portable": s.portable,
                "evidence": s.evidence,
                "sources": s.sources,
                "product": s.product,
                "take": s.take,
                "cautions": s.cautions,
                # What one day's dose contributes, keyed the same way the micronutrient
                # catalog is. Without this the app can total the food and not the pills,
                # which for vitamin D and magnesium is most of the intake.
                "provides": {k: float(v) for k, v in s.provides.items()},
                "course": [{"doses": c.doses, "perWeek": c.per_week} for c in s.course],
            }
            for s in rm.supplements
        ],
        "nutrition": {
            "targets": {
                "kcal": n.targets.kcal,
                "proteinG": n.targets.protein_g,
                "carbsG": n.targets.carbs_g,
                "fatG": n.targets.fat_g,
                "notes": n.targets.notes.strip(),
                "nutrients": {
                    "kcal": n.targets.kcal,
                    "macros": {
                        "protein": n.targets.protein_g,
                        "carbs": n.targets.carbs_g,
                        "fat": n.targets.fat_g,
                    },
                    "micros": {m.id: m.target for m in n.micronutrients if m.target is not None},
                },
            },
            "micronutrients": [
                {
                    "id": m.id,
                    "label": m.label,
                    "unit": m.unit,
                    "target": m.target,
                    "ceiling": m.ceiling,
                    "note": " ".join(m.note.split()),
                }
                for m in n.micronutrients
            ],
            "templates": [_meal(m) for m in n.templates],
            "week": {day: [_meal(m) for m in meals] for day, meals in n.week.items()},
            "alternates": [_meal(m) for m in n.alternates],
            "swaps": n.swaps,
        },
        "dayShape": {
            "wakeDefault": rm.day_shape.wake_default,
            "bedTarget": rm.day_shape.bed_target,
            "work": {
                "commuteMinutes": rm.day_shape.work.commute_minutes,
                "shifts": [
                    {"day": s.day, "start": s.start, "end": s.end} for s in rm.day_shape.work.shifts
                ],
            },
            "events": [
                {
                    "id": e.id,
                    "kind": e.kind,
                    "anchor": e.anchor,
                    "offset": e.offset,
                    "ref": e.ref,
                    "slot": e.slot,
                    "title": e.title,
                    "exercises": e.exercises,
                    "muscles": e.muscles,
                    "days": e.days,
                    "optional": e.optional,
                    "earliest": e.earliest,
                    "latest": e.latest,
                    "gap": e.gap,
                    "avoidClass": e.avoid_class,
                    "note": e.note,
                }
                for e in rm.day_shape.events
            ],
        },
        "body": {
            "ignore": rm.body.ignore,
            "groups": [
                {
                    "id": g.id,
                    "name": g.name,
                    "side": g.side,
                    "members": g.members,
                    "recoveryHours": g.recovery_hours,
                    "parent": g.parent,
                }
                for g in rm.body.groups
            ],
        },
        "metrics": {
            "baseline": rm.metrics.baseline,
            # `exerciseIds` is written even when empty: Swift's synthesised Decodable does
            # not fall back to a property's default for an absent key.
            "benchmarks": [
                {"name": b.name, "target": b.target, "exerciseIds": b.exercise_ids}
                for b in rm.metrics.benchmarks
            ],
            "scans": [
                {
                    "date": s.date,
                    "method": s.method,
                    "weightLb": s.weight_lb,
                    "fatLb": s.fat_lb,
                    "leanBmcLb": s.lean_bmc_lb,
                    "fatPct": s.fat_pct,
                    "vatG": s.vat_g,
                    "bmdTotal": s.bmd_total,
                    "bmdTScore": s.bmd_t_score,
                }
                for s in rm.metrics.scans
            ],
            "rmr": (
                {
                    "kcal": rm.metrics.rmr.kcal,
                    "date": rm.metrics.rmr.date,
                    "method": rm.metrics.rmr.method,
                    "weightLbAtTest": rm.metrics.rmr.weight_lb_at_test,
                    "leanLbAtTest": rm.metrics.rmr.lean_lb_at_test,
                    "nonExerciseFactor": rm.metrics.rmr.non_exercise_factor,
                }
                if rm.metrics.rmr
                else None
            ),
            # Per-person body-composition constants, null for a catalog with no scans behind
            # them. Null is what makes the app say "no estimate" rather than quietly
            # substituting zeros or the other person's numbers.
            "calibration": (
                {
                    "weightBiasLb": rm.metrics.calibration.weight_bias_lb,
                    "leanDriftLbPerDay": rm.metrics.calibration.lean_drift_lb_per_day,
                }
                if rm.metrics.calibration
                else None
            ),
            # The composition target and the weekly rates the goal line is drawn at. Null on
            # the same rule as the calibration above - a goal line starts at the newest scan,
            # so a catalog with no scans has nowhere to start one.
            "compGoal": (
                {
                    "targetFatPct": rm.metrics.comp_goal.target_fat_pct,
                    "fatLossLbPerWeek": rm.metrics.comp_goal.fat_loss_lb_per_week,
                    "leanGainLbPerWeek": rm.metrics.comp_goal.lean_gain_lb_per_week,
                }
                if rm.metrics.comp_goal
                else None
            ),
        },
        # The periodic layer, which was loaded into the roadmap and then dropped. Massage,
        # sauna, chiro and acupuncture rendered to paper and stopped; on the phone they did
        # not exist.
        "recovery": [
            {
                "id": m.id,
                "name": m.name,
                "frequency": m.frequency,
                "timingRule": m.timing_rule,
                "caution": m.caution,
            }
            for m in rm.modalities
        ],
        "monthly": {
            "weeks": [
                {
                    "week": w.week,
                    "focus": w.focus,
                    "events": [
                        {"ref": e.ref, "day": e.day, "count": e.count, "note": e.note}
                        for e in w.events
                    ],
                }
                for w in rm.monthly.weeks
            ],
            "checklist": rm.monthly.monthly,
        },
    }


# Where each app expects the exported plan. The iOS app bundles a resource, the Android app
# an asset; both are read-only to the app, and both are overwritten wholesale by an export.
# Each target is where that app bundles its plan: `plan export --target ios|android`.
TARGETS = {
    "ios": Path("ios") / "FitnessTrainer" / "Resources" / "plan.json",
    "android": Path("android") / "app" / "src" / "main" / "assets" / "plan.json",
}


def write_plan(
    root: Path,
    rm: Roadmap | None = None,
    target: str = "ios",
    out: Path | None = None,
) -> Path:
    """Write ``plan.json`` where the chosen app reads it."""
    if out is None:
        if target not in TARGETS:
            raise SystemExit(f"unknown export target: {target}")
        out = root / TARGETS[target]
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(
        json.dumps(build_plan(rm), indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return out
