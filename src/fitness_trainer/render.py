"""Render the roadmap models into human-readable markdown files in ``plans/``."""

from __future__ import annotations

from datetime import date
from pathlib import Path

from . import calendar as cal
from .models import DayEvent, DayShape, Exercise, Modality, MonthEvent, Phase, Roadmap

DISCLAIMER = (
    "> _Educational plan built from your own reports. Not medical advice. "
    "Clear loaded/overhead progressions against comfort and consult a "
    "physician or physiotherapist about any injury before heavy loading._\n"
)

_GENERATED = (
    "_Generated from the YAML catalogs. Edit the data, not this file — re-run `plan render`._"
)


def render_week(phase: Phase, rm: Roadmap) -> str:
    """Calendar-first weekly view: the whole week in one grid, minimal scrolling."""
    out = [
        f"# {phase.name}\n",
        f"**When:** {phase.when}\n",
        phase.summary + "\n",
        DISCLAIMER,
        "",
        cal.to_html(phase, rm),
        _GENERATED,
    ]
    return "\n".join(out)


_FREQ_LABEL = {
    "daily": "Daily core — take every day",
    "training_days": "Training days only",
    "as_needed": "As-needed — only when it applies",
}

# How much the dose and timing can be trusted, spelled out rather than implied.
_EVIDENCE_LABEL = {
    "strong": "**strong**",
    "moderate": "moderate",
    "weak": "weak",
    "none": "*none*",
}


def render_supplements(rm: Roadmap) -> str:
    out = ["# Supplement Schedule\n", DISCLAIMER, ""]
    daily = sum(1 for s in rm.supplements if s.frequency == "daily")
    out.append(
        "Rule: fat-soluble with a fatty meal (breakfast has eggs), minerals and "
        "adaptogens at night, creatine daily, fibre_supplement an hour clear of everything else. "
        f"Only the **{daily} daily core** are every-day; the rest are conditional.\n"
    )
    for freq in ("daily", "training_days", "as_needed"):
        group = [s for s in rm.supplements if s.frequency == freq]
        if not group:
            continue
        out.append(f"## {_FREQ_LABEL[freq]}\n")
        out.append("| Supplement | Dose | When | Evidence | Why |")
        out.append("|---|---|---|---|---|")
        for s in group:
            name = s.name if s.owned else f"{s.name} **(buy)**"
            if s.standby:
                name += " *(standby)*"
            why = s.rationale.replace("\n", " ")
            out.append(
                f"| {name} | {s.dose} | {s.timing} | {_EVIDENCE_LABEL[s.evidence]} | {why} |"
            )
        out.append("")
        out.append("<details><summary>Sources</summary>\n")
        for s in group:
            out.append(f"**{s.name}**\n")
            for source in s.sources:
                out.append(f"- {source}")
            out.append("")
        out.append("</details>\n")
    buys = [s.name for s in rm.supplements if not s.owned]
    if buys:
        out.append("**To buy:** " + ", ".join(buys) + ".\n")
    out.append(render_day_shape(rm))
    out.append(_GENERATED)
    return "\n".join(out)


_ANCHOR_LABEL = {"wake": "wake", "bed": "bedtime", "class": "the session"}


def _day_event_minutes(e: DayEvent, shape: DayShape) -> int:
    """Minutes from the wake stamp, for sorting the day-shape table into chronological order.

    The three anchors aren't independently comparable - `bed` and `class` have no clock
    time until the day actually happens - so each is reprojected onto the wake anchor
    using the catalog's own defaults: the wake-to-bed gap from `wake_default`/`bed_target`
    for anchor: bed, and the day's first `kind: session` event's own wake offset for
    anchor: class, since `class` is defined as relative to that same session.
    """
    if e.anchor == "bed":
        wake_h, wake_m = (int(x) for x in shape.wake_default.split(":"))
        bed_h, bed_m = (int(x) for x in shape.bed_target.split(":"))
        return (bed_h * 60 + bed_m) - (wake_h * 60 + wake_m) + e.offset
    if e.anchor == "class":
        session = next((s for s in shape.events if s.kind == "session"), None)
        return (session.offset if session else 0) + e.offset
    return e.offset


def render_day_shape(rm: Roadmap) -> str:
    """The day laid out against the wake stamp, not the clock.

    Actual times are computed on the phone once you tap "I'm awake"; this is the shape
    those times come from.
    """
    shape = rm.day_shape
    out = [
        "## The day, measured from when you woke up\n",
        f"Both ends of the night are fixed: **{shape.bed_target} to {shape.wake_default}**, "
        "every day. Waking late shortens the night rather than delaying it, because regular "
        "timing is the part worth protecting. Booked classes are pinned to their real times; "
        "the morning half of everything below moves with the wake stamp.\n",
        "| When | What | Note |",
        "|---|---|---|",
    ]
    for e in sorted(shape.events, key=lambda e: _day_event_minutes(e, shape)):
        sign = "+" if e.offset >= 0 else "−"
        when = f"{_ANCHOR_LABEL.get(e.anchor, e.anchor)} {sign}{abs(e.offset)} min"
        if e.offset == 0:
            when = _ANCHOR_LABEL.get(e.anchor, e.anchor)
        if e.ref:
            what = e.ref
        elif e.slot:
            what = f"{e.slot} supplements"
        elif e.title:
            what = f"**{e.title}** — " + ", ".join(
                rm.exercises[x].name for x in e.exercises if x in rm.exercises
            )
        else:
            # session / wind-down / sleep events name no target.
            what = {"winddown": "wind down", "sleep": "lights out"}.get(e.kind, e.kind)
        out.append(f"| {when} | {what.replace('_', ' ')} | {e.note} |")
    out.append("")
    return "\n".join(out)


def render_nutrition(rm: Roadmap) -> str:
    n = rm.nutrition
    t = n.targets
    out = ["# Nutrition Plan\n", DISCLAIMER, ""]
    out.append(
        f"**Daily targets:** {t.kcal} kcal · **{t.protein_g} g protein** · "
        f"{t.carbs_g} g carbs · {t.fat_g} g fat\n"
    )
    out.append(t.notes.strip() + "\n")
    out.append("## Meal templates\n")
    for m in n.templates:
        out.append(f"**{m.slot.title()} — {m.name}** ({m.protein_g} g protein, {m.kcal} kcal)")
        for item in m.items:
            out.append(f"- {item}")
        out.append("")
    out.append("## 7-day meal grid\n")
    slot_order = ["breakfast", "lunch", "snack", "dinner"]
    slot_label = {"breakfast": "Breakfast", "lunch": "Lunch", "snack": "Snack", "dinner": "Dinner"}
    days = list(n.week.keys())
    out.append("| Meal | " + " | ".join(days) + " |")
    out.append("|---|" + "|".join(["---"] * len(days)) + "|")
    for slot in slot_order:
        cells = []
        for day in days:
            # first non-casein meal for this slot (casein shown in the totals row)
            picks = [m.name for m in n.week[day] if m.slot == slot and "Casein" not in m.name]
            cells.append(picks[0] if picks else "—")
        out.append(f"| **{slot_label[slot]}** | " + " | ".join(cells) + " |")
    totals = []
    for day in days:
        p = sum(m.protein_g for m in n.week[day])
        totals.append(f"{p} g")
    out.append("| **Protein/day** | " + " | ".join(totals) + " |")
    out.append("\n_+ optional bedtime casein or post-workout whey only to top up to ~140 g._")
    out.append("\n## Swaps\n")
    for cat, opts in n.swaps.items():
        out.append(f"**{cat.replace('_', ' ').title()}:** " + ", ".join(opts))
    out.append("\n" + _GENERATED)
    return "\n".join(out)


# The emoji lives here rather than in the YAML, which is where it used to be baked into the
# event strings. Presentation is the renderer's job; the catalog's job is to say which
# modality, how often, and on what day.
_MODALITY_ICON = {
    "massage": "\U0001f486",
    "sauna": "♨️",
    "cold_plunge": "\U0001f9ca",
    "chiro": "\U0001fa7a",
    "acupuncture": "\U0001faa1",
}


def _month_event(event: MonthEvent, by_id: dict[str, Modality]) -> str:
    """One periodic item as a table cell: icon, name, how many, and where it's pinned."""
    modality = by_id[event.ref]
    icon = _MODALITY_ICON.get(event.ref, "•")
    parts = [f"{icon} {modality.name}"]
    if event.count > 1:
        parts.append(f"x{event.count}")
    if event.day:
        parts.append(f"({event.day})")
    line = " ".join(parts)
    return f"{line} - {event.note}" if event.note else line


def render_monthly(rm: Roadmap) -> str:
    m = rm.monthly
    out = ["# Monthly Planner\n", DISCLAIMER, ""]
    out.append(
        "The weekly calendar repeats every week. This is the **periodic layer** - the "
        "recovery you can't do weekly (massage, sauna, chiro/acupuncture) - and a training "
        "focus so each month progresses.\n"
    )
    out.append("| Week | Training focus | Recovery & wellness |")
    out.append("|---|---|---|")
    by_id = {mod.id: mod for mod in rm.modalities}
    for w in m.weeks:
        events = "<br>".join(_month_event(e, by_id) for e in w.events) or "&nbsp;"
        out.append(f"| **Week {w.week}** | {w.focus} | {events} |")
    out.append("\n## Once a month\n")
    for item in m.monthly:
        out.append(f"- {item}")
    out.append("\n" + _GENERATED)
    return "\n".join(out)


def render_recovery(rm: Roadmap) -> str:
    out = ["# Recovery & Wellness\n", DISCLAIMER, ""]
    out.append(
        "Hard rule: **cold plunge is NOT within 4-6h after strength** (it blunts muscle growth).\n"
    )
    out.append("| Modality | Frequency | Timing | Note |")
    out.append("|---|---|---|---|")
    for m in rm.modalities:
        out.append(f"| {m.name} | {m.frequency} | {m.timing_rule} | {m.caution} |")
    out.append("\n" + _GENERATED)
    return "\n".join(out)


def render_exercise_library(rm: Roadmap) -> str:
    out = ["# Exercise Library\n"]
    out.append(
        "Every movement has a gym and a home variant. Home means bodyweight, loop and flat "
        "bands, a pull-up bar, a foam roller and a rower - see `equipment.yaml`.\n"
    )
    by_pattern: dict[str, list[Exercise]] = {}
    for ex in rm.exercises.values():
        by_pattern.setdefault(ex.pattern, []).append(ex)
    for pattern in sorted(by_pattern):
        out.append(f"## {pattern.title()}\n")
        for ex in by_pattern[pattern]:
            prehab = f" · _prehab: {', '.join(ex.prehab_for)}_" if ex.prehab_for else ""
            out.append(f"### {ex.name}{prehab}")
            if ex.muscles:
                # Warm-up and mobility drills carry none by design — see exercises.yaml.
                out.append(f"- **Muscles:** {', '.join(ex.muscles)}")
            out.append(f"- **Gym:** {ex.gym}")
            out.append(f"- **Home:** {ex.home}")
            if ex.notes:
                out.append(f"- **Notes:** {ex.notes}")
            out.append("")
    out.append(_GENERATED)
    return "\n".join(out)


def render_roadmap(rm: Roadmap) -> str:
    m = rm.metrics
    out = ["# Roadmap — Recomposition to 15% Body Fat\n", DISCLAIMER, ""]
    out.append("## Baseline\n")
    out.append("| Metric | Value |")
    out.append("|---|---|")
    for k, v in m.baseline.items():
        out.append(f"| {k.replace('_', ' ').title()} | {v} |")
    out.append("\n## Strategy\n")
    out.append(
        "**Body recomposition** — slight calorie deficit + high protein + progressive "
        "resistance training. Low training age makes simultaneous fat-loss and "
        "muscle-gain realistic. Re-scan body composition every 4-6 months if you can.\n"
    )
    out.append("## Monthly goals\n")
    for g in m.month_goals:
        out.append(f"### {g.span}")
        out.append(f"- **Focus:** {g.focus}")
        out.append(f"- **Target:** {g.target}\n")
    out.append("## Functional benchmarks\n")
    for b in m.benchmarks:
        out.append(f"- **{b.name}:** {b.target}")
    out.append("\n## Plans in this repo\n")
    out.append("- [Weekly plan — Phase 0 (July)](../plans/10-week-phase0-july.md)")
    out.append("- [Weekly plan — Phase 1 (gym)](../plans/11-week-phase1-gym.md)")
    out.append("- [Monthly planner](../plans/05-monthly-planner.md)")
    out.append("- [Supplements](../plans/20-supplements.md)")
    out.append("- [Nutrition](../plans/30-nutrition.md)")
    out.append("- [Recovery](../plans/40-recovery.md)")
    out.append("- [Exercise library](../plans/50-exercise-library.md)")
    out.append(f"\n_Last generated {date.today().isoformat()}._")
    return "\n".join(out)


def write_all(root: Path) -> list[Path]:
    """Render everything into ``plans/`` and ``docs/roadmap.md``. Returns written paths."""
    from .loader import load_roadmap

    data = load_roadmap()
    plans = root / "plans"
    plans.mkdir(parents=True, exist_ok=True)
    (root / "docs").mkdir(parents=True, exist_ok=True)

    written: list[Path] = []

    def _w(path: Path, text: str) -> None:
        path.write_text(text.rstrip() + "\n", encoding="utf-8")
        written.append(path)

    phase_files = {
        "phase0_july": plans / "10-week-phase0-july.md",
        "phase1_gym": plans / "11-week-phase1-gym.md",
    }
    for phase in data.phases:
        target = phase_files.get(phase.id, plans / f"week-{phase.id}.md")
        _w(target, render_week(phase, data))

    _w(plans / "05-monthly-planner.md", render_monthly(data))
    _w(plans / "20-supplements.md", render_supplements(data))
    _w(plans / "30-nutrition.md", render_nutrition(data))
    _w(plans / "40-recovery.md", render_recovery(data))
    _w(plans / "50-exercise-library.md", render_exercise_library(data))
    _w(root / "docs" / "roadmap.md", render_roadmap(data))
    return written
