import Foundation

/// Turns "you woke at 06:40" into a timed day.
///
/// Pure, like `AdaptiveEngine`: no SwiftData, no `Date()` of its own, everything by
/// argument. The rules it encodes come from `day.yaml` and the catalog, not from here —
/// this only does the arithmetic and the two placement rules that need to look at the
/// whole day at once:
///
/// 1. **Pinned wins.** A slot with a `time` is a booked class. Events anchored to the
///    session hang off it, and the surrounding meals give it room.
/// 2. **Gaps are honoured.** Fibre supplement binds minerals, so its event declares a `gap` and
///    gets pushed until it has that much clear air from every other supplement event.
enum DayPlanner {

    struct PlannedEvent: Identifiable, Hashable {
        enum Kind: String { case supplement, meal, session, routine, winddown, sleep, wake }

        let id: String
        let kind: Kind
        let title: String
        let detail: String
        var time: Date
        /// A booked class, which does not move.
        let pinned: Bool
        /// Supplement ids or the meal id this event ticks off, for the Today list.
        let refs: [String]
        /// For a routine: what ticking it warms. Empty for everything else.
        ///
        /// Carried through the planner so the Today row can write its log without going back
        /// to the plan — the row already knows which event it is.
        var muscles: [String] = []
        /// Set when the day had no slot meeting this event's spacing rule and everything in
        /// it was optional. The row still shows, greyed and with the reason, but it doesn't
        /// fire a reminder — an as-needed dose is worth skipping, not worth crowding a dose
        /// that isn't.
        var deferred: Bool = false
        var deferredReason: String = ""
        /// Already ticked, so `time` is when it actually happened rather than a plan. Settled
        /// events never move, and everything spaced against them measures from the real time.
        var settled: Bool = false
        /// The user pinned this time for today, so it is fixed the way a settled event is —
        /// but for a different reason. `settled` means "already ticked, this time is fact";
        /// this means "not done, and I said when". Two flags because they are two questions,
        /// and one predicate answering two questions has bitten this codebase repeatedly.
        var moved = false
        /// True when the plan offers this rather than expecting it.
        var optional = false
    }

    /// The day, in order.
    ///
    /// - Parameters:
    ///   - date: the day being planned; only its calendar day is used.
    ///   - wake: the logged wake stamp, or nil to fall back to `shape.wakeDefault`.
    ///   - shape: `day.yaml`, decoded.
    ///   - slots: the phase's slots for this day.
    ///   - meals: the day's meals.
    ///   - supplements: the supplements due today (already filtered for training days).
    static func plan(
        date: Date,
        wake: Date?,
        shape: DayShape,
        slots: [Slot],
        meals: [Meal],
        supplements: [Supplement],
        // When each supplement was actually ticked today. Spacing rules measure from these
        // rather than from the planned times, so a stack taken an hour late pushes the
        // doses that have to stay clear of it.
        takenAt: [String: Date] = [:],
        // One-day changes to when a planned event happens, keyed by `day.yaml` event id.
        // Replaces the anchor arithmetic for that event and bypasses its clamps: the caps
        // model where the arithmetic should land, not what the user may choose.
        overrides: [String: Date] = [:],
        // The periodic layer: recovery modalities and which week of the month places which
        // one. Defaulted like the rest of this list, not because a real day plans without
        // it, but because most of this file's own tests build a day out of just `shape`.
        monthly: MonthlyPlan = MonthlyPlan(weeks: [], checklist: []),
        recovery: [Modality] = [],
        calendar: Calendar = .current
    ) -> [PlannedEvent] {
        // Anchors use the wake stamp verbatim while the clamps are built on `date`, so a
        // stamp from another day would produce a day half in each. Projecting the time of
        // day onto `date` keeps the two coherent whatever the caller passes.
        let wakeTime = wake.map { stamp in
            let parts = calendar.dateComponents([.hour, .minute], from: stamp)
            return clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0, on: date, calendar: calendar)
        } ?? clock(shape.wakeDefault, on: date, calendar: calendar)
        let bed = bedtime(shape: shape, date: date, calendar: calendar)
        let sessionTime = firstSessionTime(
            slots: slots, shape: shape, wake: wakeTime, date: date, calendar: calendar
        )

        var out: [PlannedEvent] = [
            PlannedEvent(
                id: "wake",
                kind: .wake,
                title: "Awake",
                detail: "",
                time: wakeTime,
                pinned: true,
                refs: []
            )
        ]

        // Supplements claimed by name are dropped from their slot's group event, so
        // casein doesn't appear twice on a night it's needed.
        let claimed = Set(shape.events.filter { $0.kind == "supplement" }.map(\.ref).filter { !$0.isEmpty })

        for event in shape.events {
            // `days:` is empty on everything but the cold plunge. An event restricted to
            // days it isn't is not late — it doesn't happen.
            if !event.days.isEmpty, !event.days.contains(PlanDates.dayKey(date)) { continue }

            // The plunge's rule is that cold must not follow strength or a weighted
            // class: it blunts the growth signal for hours. Tue/Thu are the non-lifting
            // days in both phases, which is why it sits there — but a lift swapped onto a
            // Tuesday makes the plunge wrong, and the planned slots are what this can see.
            // A session logged as a swap isn't visible here, and keeping it that way is
            // what makes this function pure.
            //
            // Deliberately not `creditsExposure`: that flag is also true for a mobility
            // slot that names exercise ids (banded prehab), because that work needs to
            // credit its muscles. Banded prehab is not resistance training and is not what
            // this rule is about — Home Prehab on a phase-0 Tuesday must not suppress the
            // plunge it's scheduled alongside.
            if event.id == "cold_plunge",
               slots.contains(where: { TrainingKinds.resistance.contains($0.kind) }) {
                continue
            }

            guard let anchor = anchorTime(
                event, wake: wakeTime, bed: bed, session: sessionTime
            ) else { continue }

            let override = overrides[event.id]
            var placed = override ?? clamp(
                anchor.addingTimeInterval(Double(event.offset) * 60),
                event: event,
                date: date,
                calendar: calendar
            )
            // Morning mobility's offset is a medical floor, not a preference — intradiscal
            // pressure is ~240% of its resting value right on waking, and the event
            // deliberately carries no `latest:` cap for `clamp` to bypass. An override may
            // still push it later (more time upright only discharges more pressure), but
            // never earlier than wake+offset would have placed it. Same class of rule as
            // the cold-plunge guard above, by event id because it's a property of this one
            // event, not something `day.yaml` models generically.
            if event.id == "morning_mobility", override != nil {
                placed = max(placed, anchor.addingTimeInterval(Double(event.offset) * 60))
            }
            // A late wake can drag an event under its own `latest` cap and out the far side
            // of the morning; nothing belongs before you were awake. This floor applies to an
            // override too — you cannot have eaten before you got up.
            placed = max(placed, wakeTime)
            // Eating ten minutes before a weighted circuit is worse than eating an hour
            // before it, so a meal that lands too close to a booked class moves earlier —
            // unless the user placed it there on purpose, in which case adjusting it here
            // would report `moved: true` while quietly showing a different time than the
            // one they set.
            if override == nil, event.kind == "meal", event.avoidClass > 0, let sessionTime {
                let buffer = Double(event.avoidClass) * 60
                let deadline = sessionTime.addingTimeInterval(-buffer)
                if placed > deadline && placed < sessionTime {
                    placed = deadline
                }
            }

            switch event.kind {
            case "supplement":
                let due = supplementsFor(event, all: supplements, claimed: claimed)
                guard !due.isEmpty else { continue }
                // Once every item in a group is ticked, the event is history: show when it
                // actually happened, and let the rest of the day space itself against that.
                let ticks = due.compactMap { takenAt[$0.id] }
                let settled = ticks.count == due.count
                out.append(PlannedEvent(
                    id: event.id,
                    kind: .supplement,
                    title: due.map(\.name).joined(separator: " · "),
                    detail: event.note.isEmpty ? due.map(\.dose).joined(separator: " · ") : event.note,
                    time: settled ? (ticks.max() ?? placed) : placed,
                    pinned: false,
                    refs: due.map(\.id),
                    settled: settled,
                    // `settled` wins over `moved` here, in the one place both are known,
                    // rather than in `TimelineEntry` — which reads `pinned`/`moved` and has
                    // never heard of `settled`. Without this a settled group with a live
                    // override would show a recorded fact under the "I chose this" mark.
                    moved: override != nil && !settled
                ))

            case "meal":
                guard let meal = meals.first(where: { $0.slot == event.ref }) else { continue }
                out.append(PlannedEvent(
                    id: event.id,
                    kind: .meal,
                    title: meal.name,
                    detail: "\(meal.proteinG) g protein · \(meal.kcal) kcal",
                    time: placed,
                    pinned: false,
                    refs: [meal.id],
                    moved: override != nil
                ))

            case "session":
                // Unbooked work — home strength, prehab, zone-2. Pinned classes are added
                // afterwards at their own times. Two floating slots on one day are spaced
                // half an hour apart rather than stacked on the same minute.
                let floating = slots.filter { $0.time.isEmpty && $0.kind != "rest" }
                for (index, slot) in floating.enumerated() {
                    out.append(PlannedEvent(
                        id: "session.\(slot.id)",
                        kind: .session,
                        title: slot.optional ? "Optional: \(slot.title)" : slot.title,
                        detail: slot.detail,
                        time: placed.addingTimeInterval(Double(index) * 30 * 60),
                        pinned: false,
                        refs: [slot.title],
                        moved: override != nil
                    ))
                }

            case "routine":
                // A fixed daily block — the morning mobility work. Unlike a session it
                // isn't drawn from the week's template, so it still runs on a rest day.
                // `refs` carries the exercise ids so the row can list them without the
                // planner needing the exercise catalog.
                out.append(PlannedEvent(
                    id: event.id,
                    kind: .routine,
                    title: event.title,
                    detail: event.note,
                    time: placed,
                    pinned: false,
                    refs: event.exercises,
                    muscles: event.muscles,
                    moved: override != nil,
                    optional: event.optional
                ))

            case "winddown":
                // `moved` is set for consistency with every other case even though
                // `TodayView.retimable` refuses a plan-move for `.winddown`, so this can
                // never actually be true today — keeping the field honest here costs
                // nothing and doesn't depend on that UI choice staying put.
                out.append(PlannedEvent(
                    id: event.id,
                    kind: .winddown,
                    title: "Wind down",
                    detail: event.note,
                    time: placed,
                    pinned: false,
                    refs: [],
                    moved: override != nil
                ))

            case "sleep":
                // Same as `.winddown` above: `TodayView.retimable` refuses this kind too.
                out.append(PlannedEvent(
                    id: event.id,
                    kind: .sleep,
                    title: "Sleep",
                    detail: "Same time every night",
                    time: placed,
                    pinned: false,
                    refs: [],
                    moved: override != nil
                ))

            default:
                continue
            }
        }

        // The periodic layer. Week-of-month lives in monthly.yaml rather than as a field on
        // a day.yaml event: day.yaml describes the shape of every day, and "second week of
        // the month" isn't that. Only items pinned to a weekday are placed — a count with
        // no date belongs on the More tab, since putting it on an arbitrary day invents one.
        let weekOfMonth = PlanDates.weekOfMonth(date, calendar: calendar)
        let dayKey = PlanDates.dayKey(date)
        let recoveryByID = Dictionary(uniqueKeysWithValues: recovery.map { ($0.id, $0) })
        for week in monthly.weeks where week.week == weekOfMonth {
            for monthEvent in week.events where monthEvent.day == dayKey {
                guard let modality = recoveryByID[monthEvent.ref] else { continue }
                out.append(PlannedEvent(
                    id: "monthly.\(monthEvent.ref)",
                    kind: .routine,
                    title: modality.name,
                    detail: monthEvent.note.isEmpty ? modality.timingRule : monthEvent.note,
                    time: wakeTime.addingTimeInterval(4 * 3600),
                    pinned: false,
                    refs: [],
                    optional: true
                ))
            }
        }

        for slot in slots where !slot.time.isEmpty {
            out.append(PlannedEvent(
                id: "session.\(slot.id)",
                kind: .session,
                title: slot.optional ? "Optional: \(slot.title)" : slot.title,
                detail: slot.detail,
                time: clock(slot.time, on: date, calendar: calendar),
                pinned: true,
                refs: [slot.title]
            ))
        }

        return separate(
            out.sorted { $0.time < $1.time },
            shape: shape,
            supplements: supplements,
            wake: wakeTime,
            bed: bed,
            date: date,
            calendar: calendar
        )
    }

    // MARK: - Placement

    private static func anchorTime(
        _ event: DayEvent,
        wake: Date,
        bed: Date,
        session: Date?
    ) -> Date? {
        switch event.anchor {
        case "wake": return wake
        case "bed": return bed
        case "class": return session      // nil on a day with nothing booked: event drops
        default: return nil
        }
    }

    /// Bedtime: the same clock time every day, whatever time you got up.
    ///
    /// This used to be wake + 16 h, which meant an 08:30 lie-in pushed bed to 00:30 and
    /// bought a later morning tomorrow — the schedule drifting one late night at a time.
    /// Regular sleep timing is worth more than topping every night up to eight hours, so a
    /// late wake now costs a shorter night and nothing else.
    static func bedtime(shape: DayShape, date: Date, calendar: Calendar = .current) -> Date {
        clock(shape.bedTarget, on: date, calendar: calendar)
    }

    private static func clamp(_ time: Date, event: DayEvent, date: Date, calendar: Calendar) -> Date {
        var out = time
        if !event.earliest.isEmpty {
            out = max(out, clock(event.earliest, on: date, calendar: calendar))
        }
        if !event.latest.isEmpty {
            out = min(out, clock(event.latest, on: date, calendar: calendar))
        }
        return out
    }

    /// Move `gap`-declaring supplement events until they have clear air on both sides.
    ///
    /// Only supplements collide this way — a meal next to a fiber dose is fine, another
    /// supplement is not. The search goes both directions and stays inside the event's own
    /// window: an earlier-only-forwards version walked the afternoon fiber dose past the
    /// dinner supplements, past the magnesium, past the casein and out the far side of
    /// bedtime, which is how fibre_supplement ended up scheduled for 00:30.
    private static func separate(
        _ events: [PlannedEvent],
        shape: DayShape,
        supplements: [Supplement],
        wake: Date,
        bed: Date,
        date: Date,
        calendar: Calendar
    ) -> [PlannedEvent] {
        // An event is skippable when everything in it is as-needed: fibre_supplement on a low-veg
        // day has six other days to land on, and no reason to displace the magnesium.
        let optional = Set(supplements.filter { $0.frequency == "as_needed" }.map(\.id))
        let declared = Dictionary(
            shape.events.filter { $0.gap > 0 }.map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a }
        )
        guard !declared.isEmpty else { return events }

        var out = events
        for (index, event) in out.enumerated() {
            guard let declaration = declared[event.id] else { continue }
            // A dose already taken is a fact, not a proposal — rescheduling it would be
            // telling you to take it again at a tidier time. A dose the user moved by hand
            // is the same: they said when, and the neighbours are what should give way.
            guard !event.settled, !event.moved else { continue }
            let gap = Double(declaration.gap) * 60
            let others = out.enumerated()
                .filter { $0.offset != index && $0.element.kind == .supplement }
                .map { $0.element.time }

            // Never before waking, never after lights out, and never outside the clamps the
            // catalog set for this event.
            var lower = wake
            var upper = bed
            if !declaration.earliest.isEmpty {
                lower = max(lower, clock(declaration.earliest, on: date, calendar: calendar))
            }
            if !declaration.latest.isEmpty {
                upper = min(upper, clock(declaration.latest, on: date, calendar: calendar))
            }

            // Candidates: where it wants to be, then just clear of each neighbour on either
            // side. Closest feasible one wins, so the dose moves as little as it has to.
            var candidates = [event.time]
            for other in others {
                candidates.append(other.addingTimeInterval(gap))
                candidates.append(other.addingTimeInterval(-gap))
            }
            let feasible = candidates
                .filter { $0 >= lower && $0 <= upper }
                .filter { candidate in others.allSatisfy { abs($0.timeIntervalSince(candidate)) >= gap } }
                .min { abs($0.timeIntervalSince(event.time)) < abs($1.timeIntervalSince(event.time)) }

            guard let time = feasible else {
                // Nowhere in the day satisfies the spacing. If everything here is optional,
                // skip it today rather than taking it at a time that defeats the point —
                // fiber that blocks mineral absorption is worse than no fiber. Anything
                // daily keeps its honest time and its reminder; that call isn't the
                // planner's to make.
                if !event.refs.isEmpty, event.refs.allSatisfy(optional.contains) {
                    let hours = Int(gap / 3600)
                    out[index].deferred = true
                    out[index].deferredReason =
                        "No \(hours) h gap free today — skip it, tomorrow has room"
                }
                continue
            }
            guard time != event.time else { continue }
            out[index].time = time
        }
        return out.sorted { $0.time < $1.time }
    }

    // MARK: - Helpers

    private static func supplementsFor(
        _ event: DayEvent,
        all: [Supplement],
        claimed: Set<String>
    ) -> [Supplement] {
        if !event.ref.isEmpty {
            return all.filter { $0.id == event.ref }
        }
        return all.filter { $0.daySlot == event.slot && !claimed.contains($0.id) }
    }

    /// The day's first training session, which the pre/post-workout events hang off.
    ///
    /// A booked class supplies its own clock time. Home and gym strength days don't — they
    /// float on the wake anchor like everything else — and requiring a pinned time here
    /// would silently drop glycine, electrolytes and whey on every day whose training
    /// isn't a class, which is the whole gym phase.
    private static func firstSessionTime(
        slots: [Slot],
        shape: DayShape,
        wake: Date,
        date: Date,
        calendar: Calendar
    ) -> Date? {
        var candidates = slots
            .filter { $0.creditsExposure && !$0.time.isEmpty }
            .map { clock($0.time, on: date, calendar: calendar) }

        let floatsTraining = slots.contains { $0.creditsExposure && $0.time.isEmpty }
        if floatsTraining, let sessionEvent = shape.events.first(where: {
            $0.kind == "session" && $0.anchor == "wake"
        }) {
            let placed = clamp(
                wake.addingTimeInterval(Double(sessionEvent.offset) * 60),
                event: sessionEvent,
                date: date,
                calendar: calendar
            )
            candidates.append(max(placed, wake))
        }

        return candidates.min()
    }

    /// "HH:MM" on the given day.
    static func clock(_ hhmm: String, on date: Date, calendar: Calendar = .current) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        return clock(
            hour: parts.first ?? 0,
            minute: parts.count > 1 ? parts[1] : 0,
            on: date,
            calendar: calendar
        )
    }

    static func clock(hour: Int, minute: Int, on date: Date, calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components) ?? date
    }
}
