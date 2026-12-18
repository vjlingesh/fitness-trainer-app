"""Assemble one weekly calendar grid: training + meals + supplements + recovery,
per day, per part of day. Emitted as an HTML table so a whole week is visible at a
glance with minimal scrolling. Detailed exercise how-to lives in the Exercises section.
"""

from __future__ import annotations

from .export import TRAINING_KINDS
from .models import Phase, Roadmap

DAYPARTS = ["Morning", "Midday", "Afternoon", "Evening", "Night"]

_TIME_TO_PART = {"AM": "Morning", "midday": "Midday", "evening": "Evening", "anytime": "Morning"}

_KIND_ICON = {
    "strength": "\U0001f3cb️",
    "class": "\U0001f3cb️",
    "cardio": "\U0001f3c3",
    "mobility": "\U0001f9d8",
    "rest": "\U0001f6cc",
}

_SUPP_SHORT = {
    "probiotic": "Probiotic",
    "creatine": "Creatine",
    "d3_k2": "D3+K2",
    "d3_lichen": "D3 2500",
    "krill_oil": "Krill",
    "multivitamin": "Multivit",
    "magnesium": "Magnesium",
    "magnesium_malate": "Mg malate",
    "magnesium_cardio": "Mg cardio",
    "ashwagandha": "Ashwagandha",
    "glycine": "Glycine",
    "vitamin_c": "Vit C",
    "electrolytes": "Electrolytes",
    "whey": "Whey",
    "casein": "Casein",
    "curcumin": "Curcumin",
    "fibre_supplement": "Fibre supplement",
    "super_greens": "Greens",
}

_MEAL_ICON = {
    "breakfast": "\U0001f373",
    "lunch": "\U0001f37d️",
    "dinner": "\U0001f37d️",
    "snack": "\U0001f95b",
}


def _meal_part(meal) -> str:
    if meal.slot == "breakfast":
        return "Morning"
    if meal.slot == "lunch":
        return "Midday"
    if meal.slot == "dinner":
        return "Evening"
    # snacks
    return "Night" if "Casein" in meal.name else "Afternoon"


def _supp_part(day_slot: str, training_part: str) -> str:
    return {
        "waking": "Morning",
        "morning": "Morning",
        "lunch": "Midday",
        "afternoon": "Afternoon",
        "post_workout": "Afternoon",
        "dinner": "Evening",
        "bedtime": "Night",
        "pre_workout": training_part,
        "around_training": training_part,
    }.get(day_slot, "Morning")


# Per-event glyphs for the week grid. The deleted chips each had their own; a single glyph
# for every routine made the walk and the plunge read as mobility blocks.
_ROUTINE_ICON = {
    "morning_mobility": "\U0001f9d8",
    "meditation": "\U0001f9d8",
    "midday_walk": "\U0001f6b6",
    "cold_plunge": "\U0001f9ca",
}


def _routine_part(event) -> str:
    """Which daypart column a routine belongs in, from its offset off the wake stamp."""
    if event.offset >= 5 * 60:
        return "Midday"
    return "Morning"


def build(phase: Phase, rm: Roadmap) -> dict[str, dict[str, list[str]]]:
    """Return grid[daypart][day] -> list of chip strings."""
    days = [d.day for d in phase.week]
    grid: dict[str, dict[str, list[str]]] = {p: {d: [] for d in days} for p in DAYPARTS}

    for day_tmpl in phase.week:
        day = day_tmpl.day

        # figure out the day's main training part (for pre-workout supplements)
        training_slots = [s for s in day_tmpl.slots if s.kind in TRAINING_KINDS]
        is_training_day = bool(training_slots)
        training_part = (
            _TIME_TO_PART.get(training_slots[0].time_of_day, "Midday")
            if training_slots
            else "Midday"
        )

        # --- training / mobility / rest ---
        for slot in day_tmpl.slots:
            part = _TIME_TO_PART.get(slot.time_of_day, "Morning")
            icon = _KIND_ICON.get(slot.kind, "\U0001f4cc")
            opt = " (opt)" if slot.optional else ""
            grid[part][day].append(f"{icon} {slot.title}{opt}")

        # --- meals ---
        for meal in rm.nutrition.week.get(day, []):
            grid[_meal_part(meal)][day].append(
                f"{_MEAL_ICON.get(meal.slot, '\U0001f37d️')} {meal.name}"
            )

        # --- supplements, aggregated into one chip per daypart ---
        by_part: dict[str, list[str]] = {}
        for s in rm.supplements:
            if s.frequency == "training_days" and not is_training_day:
                continue
            # workout-bound supplements only make sense on training days
            if s.day_slot in ("pre_workout", "around_training") and not is_training_day:
                continue
            label = _SUPP_SHORT.get(s.id, s.name)
            if s.frequency == "as_needed":
                label += "*"
            by_part.setdefault(_supp_part(s.day_slot, training_part), []).append(label)
        for part, labels in by_part.items():
            grid[part][day].append("\U0001f48a " + " · ".join(labels))

        # --- recovery (rule-based placement) ---
        # Only the weekly-repeating recovery lives here; periodic items (sauna, massage,
        # chiro, acupuncture, water fast) are in the Monthly planner.
        # --- daily routines from the day shape ---
        # These aren't slots: they run every day of the week, rest days included, so they
        # come from day.yaml rather than from this phase's template. The walk, the
        # meditation and the plunge used to be strings written straight into this grid,
        # which meant the phone never saw them - day.yaml is the only file it reads.
        for event in rm.day_shape.events:
            if event.kind != "routine":
                continue
            if event.days and day not in event.days:
                continue
            icon = _ROUTINE_ICON.get(event.id, "\U0001f9d8")
            label = f"{icon} {event.title} (wake +{event.offset}m)"
            if event.optional:
                label += " (opt)"
            grid[_routine_part(event)][day].append(label)

        grid["Night"][day].append("\U0001f6cc Sleep 7.5-8.5h")

    return grid


def to_html(phase: Phase, rm: Roadmap) -> str:
    days = [d.day for d in phase.week]
    grid = build(phase, rm)
    head = "".join(f"<th>{d}</th>" for d in days)
    rows = []
    for part in DAYPARTS:
        cells = []
        for d in days:
            chips = grid[part][d]
            inner = "<br>".join(chips) if chips else "&nbsp;"
            cells.append(f"<td>{inner}</td>")
        rows.append(f"<tr><th class='rowhead'>{part}</th>{''.join(cells)}</tr>")
    return (
        "<div class='cal-wrap'>\n<table class='cal'>\n"
        f"<thead><tr><th></th>{head}</tr></thead>\n"
        f"<tbody>\n{chr(10).join(rows)}\n</tbody>\n</table>\n</div>\n\n"
        "<p class='cal-note'><em>* = as-needed (only if you're short on protein / joints "
        "are sore). Full exercise how-to (sets, gym + home variants) is in the Exercises "
        "section.</em></p>\n"
    )
