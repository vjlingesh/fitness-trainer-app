import SwiftData
import SwiftUI

/// Front and back anatomy plates, filled along the heat ramp. Fill is outstanding recovery,
/// so a hot group is one to leave alone and a cold one is ready — the screen exists to make
/// that obvious without reading anything.
///
/// Cold is still the answer to "what do I train", as it was when fill meant exposure: then
/// because the group was neglected, now because it has recovered. What cold no longer tells
/// you on its own is which of those two it is, so the list beside the plates carries days
/// since alongside it.
struct BodyView: View {
    @EnvironmentObject private var plan: PlanStore
    @Query private var sessionLogs: [SessionLog]
    /// Heat comes from the sets that were actually logged where a session has any, so the
    /// map redraws on a set as well as on a finished session.
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]

    @State private var selected: MuscleGroup?

    /// Whether the deep layer is peeled open. The cuff heads, the TVA, the psoas and the glute
    /// medius have real geometry at their real location (spec decision D1) and are hidden behind
    /// the superficial muscles until asked for — which is what a real anatomy plate does.
    @State private var deepShown = false

    /// Drives the entry sweep: the silhouette draws itself, then muscles fill to their heat
    /// head-to-foot. Reset on the way out so re-entering the tab plays it again — the screen
    /// is a reading being taken, not a static plate.
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // `now` is taken fresh here rather than cached in `@State` — a cached "now" that
        // only moved on `onAppear`/`scenePhase` was stale in both directions: decay froze,
        // and a session logged after the cache read as a future stamp and MuscleHeat
        // dropped it outright. `body` already re-evaluates whenever `sessionLogs` changes,
        // but reading `scenePhase` is still needed: it's what invalidates this view on
        // foregrounding while the tab stays mounted off-screen with no query change at all.
        let _ = scenePhase
        let now = Date()
        let heat = SessionResolver.heat(
            on: now, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )
        // Hoisted: computing this per row walked the whole log history five times over.
        let lastTrained = SessionResolver.lastTrained(
            on: now, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )
        // Recovered first, and among equally-recovered groups the one left alone longest.
        // Heat alone can't order these: a group that recovered yesterday and one never
        // trained are both zero, and only the second is actually neglected. `never` sorts
        // as the largest gap on purpose.
        let readiest = BodyView.readiness(groups: plan.plan.body.groups, heat: heat, lastTrained: lastTrained)

        Screen(title: "Body", subtitle: "Recovery, not exposure") {
            // One object you turn around, rather than a front drawing beside a back drawing.
            // The colour is decided here and painted there — see BodyMeshPayload.
            BodyMeshView(
                colours: BodyMeshPayload.colours(heat: heat, groups: plan.plan.body.groups),
                deepGroupIds: BodyMeshPayload.deepGroupIds(groups: plan.plan.body.groups),
                deepShown: deepShown,
                selectedId: selected?.id,
                onTap: { groupId in
                    selected = plan.plan.body.groups.first { $0.id == groupId }
                }
            )
            .frame(height: 400)

            layerToggle

            ramp

            VStack(alignment: .leading, spacing: 0) {
                RuledHeader(title: "Ready to train", trailing: "days since")
                    .padding(.bottom, Theme.Space.sm)
                ForEach(Array(readiest.prefix(5).enumerated()), id: \.element.group.id) { index, entry in
                    if index > 0 { RowRule(inset: 0) }
                    coldRow(entry.group, heat: entry.heat, days: entry.days)
                        // The list arrives under the plates, in its own order, once the
                        // figure has finished filling.
                        .opacity(revealed ? 1 : 0)
                        .offset(y: revealed ? 0 : 6)
                        .animation(
                            reduceMotion ? nil : Theme.sweep.delay(0.42 + Double(index) * 0.05),
                            value: revealed
                        )
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
        .onAppear { revealed = true }
        .onDisappear { revealed = false }
        .sheet(item: $selected) { group in
            GroupDetailSheet(group: group, date: Date())
                .presentationDetents([.medium])
                .presentationBackground(Theme.canvas)
        }
    }

    /// Surface / Deep. Two states rather than a stack of layers: the map answers "was this
    /// trained", and the only structures it cannot answer that for on a skin-level view are the
    /// deep ones. `Theme.done` for the selected state, never the oxide accent — the accent means
    /// heat, and a chrome control wearing it would be the second meaning the rule forbids.
    private var layerToggle: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { deep in
                let isOn = deep == deepShown
                Button {
                    withAnimation(Theme.settle) { deepShown = deep }
                } label: {
                    Text(deep ? "Deep" : "Surface")
                        .font(Theme.text(.callout, weight: .semibold))
                        .tracking(0.3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(isOn ? Theme.canvas : Theme.inkMuted)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isOn ? Theme.done : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(deep ? "Deep structures" : "Surface muscles")
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surface))
    }

    /// Groups ordered by how ready they are to be trained: most recovered first, and among
    /// equally-recovered groups the one left alone longest. Heat alone can't order these —
    /// a group that recovered yesterday and one never trained are both zero, and only the
    /// second is actually neglected. Never-trained sorts as the largest gap on purpose.
    ///
    /// Static and taking plain values so it is testable, and because the previous inline
    /// comparator was both wrong (it compared the two names in the wrong order, which is
    /// not a strict weak ordering) and too much for the type checker inside `body`.
    static func readiness(
        groups: [MuscleGroup],
        heat: [String: Double],
        lastTrained: [String: Int]
    ) -> [(group: MuscleGroup, heat: Double, days: Int?)] {
        // Roll children up into their parent before sorting. The plate draws every structure
        // — splitting the cuff into four is the whole point, because they are trained and
        // missed separately — but four cuff rows in a five-row list are four rows saying
        // nearly the same thing, and they would crowd out every other region.
        //
        // The parent takes the *warmest* of itself and its children, and the *most recent*
        // training among them. Both directions are deliberate and neither is an average: a
        // list of things ready to train must not call a region cold because three of its four
        // muscles are, and must not call it neglected because one head was missed.
        var rolledHeat: [String: Double] = [:]
        var rolledDays: [String: Int?] = [:]
        for group in groups {
            let top = group.parent.isEmpty ? group.id : group.parent
            rolledHeat[top] = max(rolledHeat[top] ?? 0, heat[group.id] ?? 0)
            if let days = lastTrained[group.id] {
                rolledDays[top] = min(rolledDays[top].flatMap { $0 } ?? Int.max, days)
            }
        }

        let rows: [(group: MuscleGroup, heat: Double, days: Int?)] = groups
            .filter { $0.parent.isEmpty }
            .map { (group: $0, heat: rolledHeat[$0.id] ?? 0, days: rolledDays[$0.id] ?? nil) }
        return rows.sorted { left, right in
            if left.heat != right.heat { return left.heat < right.heat }
            let leftDays = left.days ?? Int.max
            let rightDays = right.days ?? Int.max
            if leftDays != rightDays { return leftDays > rightDays }
            return left.group.name < right.group.name
        }
    }

    private func plate(_ regions: [BodyRegion], heat: [String: Double], caption: String) -> some View {
        let delays = BodyView.sweepDelays(regions)
        return VStack(spacing: Theme.Space.sm) {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    // The body itself sits back; the muscles are the figure's detail.
                    BodyLayout.silhouette(in: size)
                        .fill(Theme.inert.opacity(revealed ? 0.30 : 0))
                        .animation(reduceMotion ? nil : Theme.draw, value: revealed)
                    // Traced rather than stamped: the outline is what the muscles are then
                    // filled into, so drawing it first makes the sweep read as one gesture.
                    BodyLayout.silhouette(in: size)
                        .trim(from: 0, to: revealed ? 1 : 0)
                        .stroke(Theme.rule, lineWidth: 1)
                        .animation(reduceMotion ? nil : Theme.draw, value: revealed)

                    ForEach(regions) { region in
                        let value = heat[region.id] ?? 0
                        let delay = delays[region.id] ?? 0
                        muscle(region, mirrored: false, value: value, delay: delay)
                        if region.mirrored {
                            muscle(region, mirrored: true, value: value, delay: delay)
                        }
                    }
                }
            }
            Text(caption).labelStyleSmallCaps()
                .opacity(revealed ? 1 : 0)
                .animation(reduceMotion ? nil : Theme.draw.delay(0.3), value: revealed)
        }
    }

    /// Entry-sweep delay per region, head to foot. Ordered by where the muscle sits on the
    /// figure rather than by its place in the layout array, so the fill runs down the body
    /// as one pass and both plates stay in step with each other.
    static func sweepDelays(_ regions: [BodyRegion], step: Double = 0.045) -> [String: Double] {
        let ordered = regions.sorted { left, right in
            if left.bounds.midY != right.bounds.midY { return left.bounds.midY < right.bounds.midY }
            return left.id < right.id
        }
        return Dictionary(uniqueKeysWithValues: ordered.enumerated().map {
            ($0.element.id, 0.18 + Double($0.offset) * step)
        })
    }

    /// How much a group breathes: nothing at all until it genuinely owes recovery, then
    /// rising with the debt. A recovered muscle is perfectly still, which is the reading.
    static func breath(for value: Double) -> Double {
        max(0, min(value, 1) - 0.45) * 0.30
    }

    private func muscle(_ region: BodyRegion, mirrored: Bool, value: Double, delay: Double) -> some View {
        let shape = OrganicShape(points: region.points, mirrored: mirrored)
        let shown = revealed || reduceMotion ? value : 0
        let isSelected = selected?.id == region.id
        // The frame is the whole plate, so a scale has to be anchored at the muscle's own
        // centre or the bump throws it across the figure.
        let bounds = region.bounds
        let anchor = UnitPoint(
            x: mirrored ? 1 - bounds.midX : bounds.midX,
            y: bounds.midY
        )
        return shape
            .fill(Theme.heat(shown))
            .breathing(reduceMotion ? 0 : BodyView.breath(for: shown))
            .overlay(
                shape.stroke(isSelected ? Theme.ink : Theme.rule, lineWidth: isSelected ? 1.6 : 0.8)
            )
            .scaleEffect(isSelected ? 1.05 : 1, anchor: anchor)
            .animation(Theme.settle, value: isSelected)
            .contentShape(shape)
            .onTapGesture { selected = plan.plan.body.groups.first { $0.id == region.id } }
            .animation(Theme.settle, value: value)
            .animation(reduceMotion ? nil : Theme.sweep.delay(delay), value: revealed)
    }

    /// The legend is the ramp itself — one hue, dark to light, so it reads as one quantity.
    private var ramp: some View {
        HStack(spacing: Theme.Space.sm) {
            Text("recovered").font(Theme.text(.micro)).foregroundStyle(Theme.inkFaint)
            HStack(spacing: 2) {
                ForEach(0..<12, id: \.self) { step in
                    // The legend is drawn left to right as the plates fill, so the scale
                    // arrives with the reading rather than sitting there waiting for it.
                    Rectangle().fill(Theme.heat(Double(step) / 11))
                        .scaleEffect(y: revealed ? 1 : 0.25, anchor: .center)
                        .opacity(revealed ? 1 : 0)
                        .animation(
                            reduceMotion ? nil : Theme.sweep.delay(0.24 + Double(step) * 0.022),
                            value: revealed
                        )
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            Text("recovering").font(Theme.text(.micro)).foregroundStyle(Theme.inkFaint)
        }
    }

    private func coldRow(_ group: MuscleGroup, heat value: Double, days: Int?) -> some View {
        Button {
            selected = group
        } label: {
            HStack(spacing: Theme.Space.md) {
                Circle().fill(Theme.heat(value)).frame(width: 9, height: 9)
                    .breathing(reduceMotion ? 0 : BodyView.breath(for: value))
                    .animation(Theme.settle, value: value)
                Text(group.name)
                    .font(Theme.text(.body))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(days.map(String.init) ?? "never")
                    .font(Theme.figure(15, weight: .semibold))
                    .foregroundStyle(Theme.inkFaint)
            }
            .padding(.vertical, Theme.Space.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A slow breath under anything still carrying recovery debt. Amplitude comes from the heat
/// itself, so a recovered group is completely still and only real debt moves — the motion
/// says the same thing the colour does rather than decorating it. Zero amplitude installs no
/// animator at all, which is what keeps a cold map (and Reduce Motion) genuinely idle.
private struct Breathing: ViewModifier {
    let amplitude: Double

    @ViewBuilder
    func body(content: Content) -> some View {
        if amplitude <= 0.001 {
            content
        } else {
            content.phaseAnimator([false, true]) { view, up in
                view.opacity(up ? 1 : 1 - amplitude)
            } animation: { _ in Theme.breath }
        }
    }
}

private extension View {
    func breathing(_ amplitude: Double) -> some View { modifier(Breathing(amplitude: amplitude)) }
}

/// What trains a group, and when it was last hit.
struct GroupDetailSheet: View {
    let group: MuscleGroup
    let date: Date

    @EnvironmentObject private var plan: PlanStore
    @Query private var sessionLogs: [SessionLog]
    @Query private var setLogs: [SetLog]
    @Query private var customExercises: [CustomExercise]

    var body: some View {
        let days = SessionResolver.lastTrained(
            on: date, plan: plan, logs: sessionLogs, sets: setLogs, customExercises: customExercises
        )[group.id]
        let hitBy = plan.plan.exercises.filter { !Set($0.muscles).isDisjoint(with: Set(group.members)) }

        Screen(title: group.name, subtitle: summary(days)) {
            VStack(alignment: .leading, spacing: 0) {
                RuledHeader(title: "Trained by")
                    .padding(.bottom, Theme.Space.sm)
                ForEach(Array(hitBy.enumerated()), id: \.element.id) { index, exercise in
                    if index > 0 { RowRule(inset: 0) }
                    HStack {
                        Text(exercise.name)
                            .font(Theme.text(.body))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text(exercise.pattern)
                            .font(Theme.figure(12))
                            .foregroundStyle(Theme.inkFaint)
                    }
                    .padding(.vertical, Theme.Space.md)
                }
            }
        }
    }

    private func summary(_ days: Int?) -> String {
        guard let days else { return "No logged session has hit this group" }
        return days == 0 ? "Trained today" : "Last trained \(days) day\(days == 1 ? "" : "s") ago"
    }
}
