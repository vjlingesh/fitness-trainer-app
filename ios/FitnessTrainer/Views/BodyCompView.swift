import SwiftData
import SwiftUI

/// Body-comp readings, the modelled composition that follows from them, and the trend picture.
/// Reached from More, same place FT-008's health toggle lives.
///
/// The headline is `BodyComposition`: a de-biased scale weight against the newest DEXA scan's
/// lean projected forward. The scale's own body-fat reading is shown beside it and stated to be
/// logged only — it does not drive the estimate, for the reasons written out on that engine.
///
/// `BodyCalibration` stays underneath as a cross-check ("what does the scale's body-fat reading
/// correspond to"), and it keeps its honesty rules: a corrected figure is never shown without
/// the raw reading beside it, and zero anchors reads as explicitly uncalibrated rather than a
/// silently-uncorrected number.
struct BodyCompView: View {
    @EnvironmentObject private var plan: PlanStore
    @Query(sort: \ScaleReading.date, order: .reverse) private var readings: [ScaleReading]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingEntry = false
    /// The reading the edit sheet is open on, or nil when it is closed.
    @State private var editing: ScaleReading?
    @State private var showingAllReadings = false
    /// Stamped once, when the screen is built: the charts' draw-on and the pulse on today's
    /// reading are both functions of seconds since this, so one clock drives every moving thing.
    @State private var started = Date.now
    /// False while the charts are not on screen, which pauses that clock outright.
    @State private var onScreen = false

    /// Everything the screen reads from `BodyCalibration`/`TrendCorrection`, computed once per
    /// render and threaded down to the subviews that need it — `anchors` rebuilds a
    /// `DateFormatter` and scans every reading against every scan, so it must not be recomputed
    /// once per row just to draw one chart (as it was before this pass).
    struct Derived {
        /// The headline. Nil with no calibration, no scan or no reading — "no estimate", which
        /// is a catalog-with-no-scans state and is not the same thing as zeros.
        let estimate: BodyComposition.Estimate?
        /// The newest reading exactly as the scale gave it, shown beside the estimate so the
        /// screen never presents a modelled number as a measured one.
        let latestReading: (weightLb: Double, fatPct: Double)?
        let latest: BodyCalibration.Correction?
        /// The modelled series the three charts plot, oldest first — one entry per reading,
        /// each the full `BodyComposition` estimate for that morning's scale weight.
        ///
        /// **This is what the charts read, and it is the whole point of this pass.** They used
        /// to plot the raw scale weight and `BodyCalibration`'s corrected fat, which is the
        /// offset model that no longer feeds anything: with no scale reading logged on either
        /// DEXA day there are zero anchors, so "corrected body fat" was just the scale's own reading
        /// while the card above it showed the modelled figure. One screen, two answers, and the charts had the
        /// wrong one.
        let modelled: [Modelled]
        /// Raw scale weight, oldest first. The only honest chart where there is no scan to
        /// model from — weight is the one number the scale is trusted on.
        let rawWeight: [(date: Date, weightLb: Double)]
        /// Why `modelled` is empty, when it is — the sentence under the fallback chart. There
        /// are two reasons (no scan, no calibration) and they are not interchangeable: telling
        /// someone with two DEXA scans that they have none is a wrong answer that looks like a
        /// right one.
        let noCompositionReason: String?
        /// **Where each reading should have landed given the one before it**, index-aligned
        /// with `modelled`. Nil where the catalog authors no `comp_goal`.
        ///
        /// This is a different question from `BodyGoal.projected`, and it is the one a daily
        /// chart can answer. A fixed trajectory from a scan months back is a verdict on the
        /// whole block: a bad fortnight sinks it and no single good day visibly recovers it.
        /// This re-anchors every morning — "given yesterday, where should today be" — so a
        /// day's reading is legible as progress or slippage on its own. Where the block as a
        /// whole is heading is still stated, in `goalNote`.
        ///
        /// The first entry is the reading itself: there is nothing before it to judge against,
        /// and an expectation invented for it would be a verdict on a day the log does not
        /// cover.
        let expectation: [Modelled]?
        /// The authored rates, kept so `series` can build the drawn goal path against whichever
        /// reading is first *on the chart* rather than first in the log.
        let compGoal: CompGoal?
        /// "15% around 14 Mar 2027 at this rate" — the sentence under the headline. Nil with
        /// no goal, and it says "target reached" rather than a past date once it is met.
        let goalNote: String?
        let trendSuggestion: TrendCorrection.Suggestion?

        /// The plotted span: a rolling fortnight ending today. Readings older than this are
        /// still modelled and still feed the trend card — they are simply off the left of the
        /// chart, which is what makes the axis mean the same thing every day.
        let window: ClosedRange<Date>

        /// One morning's modelled composition. A named type rather than a tuple because four
        /// members of one type is exactly the shape that gets mis-ordered at a call site.
        struct Modelled {
            let date: Date
            let weightLb: Double
            let leanLb: Double
            /// Fat in pounds, not just as a share. The percentage moves when either side of
            /// the ratio does, so on a recomp it can sit still while fat mass falls and lean
            /// rises underneath it — the two masses are the chart that shows the trade.
            let fatLb: Double
            let fatPct: Double
        }
    }

    /// The window the trend is stated over. `TrendCorrection` itself takes the first and last
    /// of whatever it is handed, so the window has to be applied here or "21-day trend" means
    /// "every reading ever logged" — after a year that compares January's reading to this
    /// morning's, and `TrendCorrection.minimumReadings` counts a lifetime rather than a month.
    static let trendWindowDays = 21

    /// What the charts plot, **at most**. A fortnight is long enough for a weekly rate to show
    /// against daily scale noise and short enough that a single morning still moves the line —
    /// at 21 days, matching the trend card, a day's reading is a fifth of a pixel of slope.
    ///
    /// A ceiling rather than a fixed span: with four days of readings the axis covers four days.
    /// Holding it open at a fortnight regardless drew the whole trend into the right-hand fifth
    /// of the frame and left four fifths of empty panel, which reads as missing data rather than
    /// as a young log. See `chartWindow`.
    static let chartWindowDays = 14

    /// Static and value-taking so the window above is testable without a `@Query`.
    ///
    /// `calibration` has no default on purpose: nil is a real answer here ("no estimate") and a
    /// default is exactly how a caller reaches it without meaning to.
    static func derive(
        readings: [ScaleReading], scans: [Scan], calibration: Calibration?,
        compGoal: CompGoal?, now: Date = .now, calendar: Calendar = .current
    ) -> Derived {
        let anchors = BodyCalibration.anchors(
            scans: scans,
            readings: readings.map { .init(date: $0.date, bodyFatPct: $0.bodyFatPct) }
        )

        // Sorted here rather than trusted from the caller: `derive` is value-taking now, and
        // the chart, the window and "latest" all depend on the order.
        let oldestFirst = readings.sorted { $0.date < $1.date }

        let latest = oldestFirst.last.map { latest in
            BodyCalibration.correctedFatPct(
                for: .init(date: latest.date, bodyFatPct: latest.bodyFatPct), anchors: anchors
            )
        }

        let newest = oldestFirst.last
        // **On the newest reading's date, not on `now`.** The charts model each reading on its
        // own morning, so an estimate taken at `now` gives the card a different projected lean
        // from the one the chart's last point and its header label carry — the same "one screen,
        // two answers" defect this pass was opened to fix, an order of magnitude smaller. A
        // reading is a fact about the morning it was taken.
        let estimate = BodyComposition.estimate(
            scans: scans, calibration: calibration, scaleWeightLb: newest?.weightLb,
            on: newest?.date ?? now, calendar: calendar
        )

        let windowStart = calendar.date(byAdding: .day, value: -trendWindowDays, to: now) ?? now
        // True weight, not corrected fat mass. The fat-mass series this used to build was
        // derived from the scale's body-fat reading, which two paired DEXA/scale mornings
        // showed moves in the wrong direction over a long span — see `TrendCorrection`. A
        // constant bias cancels out of a slope, so a missing calibration costs the trend
        // nothing; it is subtracted anyway so the numbers behind the card are the real ones.
        let bias = calibration?.weightBiasLb ?? 0
        let weightByDate = oldestFirst
            .filter { $0.date >= windowStart }
            .map { ($0.date, $0.weightLb - bias) }
        // `suggest` enforces the minimum-readings rule itself, now against the window rather
        // than the whole log.
        let trendSuggestion = TrendCorrection.suggest(
            readings: weightByDate, targetLbPerWeek: -0.5, calendar: calendar
        )

        // One estimate per reading, on that reading's own date — not today's, or every chart
        // would be the newest morning's composition repeated under a row of old dates.
        let modelled = oldestFirst.compactMap { row in
            BodyComposition.estimate(
                scans: scans, calibration: calibration, scaleWeightLb: row.weightLb,
                on: row.date, calendar: calendar
            ).map {
                Derived.Modelled(
                    date: row.date, weightLb: $0.trueWeightLb, leanLb: $0.trueLeanLb,
                    fatLb: $0.trueFatLb, fatPct: $0.trueFatPct
                )
            }
        }
        // Each reading's expectation, from the reading before it at the authored weekly rates
        // over the days between them. Built over the whole log rather than the plotted window,
        // so the first reading *on* the chart is still judged against the one before it rather
        // than losing its verdict to the window's edge.
        let expectation: [Derived.Modelled]? = compGoal.map { goal in
            modelled.enumerated().map { index, row in
                guard index > 0 else { return row }
                let previous = modelled[index - 1]
                let days = calendar.dateComponents(
                    [.day], from: calendar.startOfDay(for: previous.date),
                    to: calendar.startOfDay(for: row.date)
                ).day ?? 0
                let lean = BodyGoal.dailyExpectation(
                    previous: previous.leanLb, ratePerWeek: goal.leanGainLbPerWeek, days: days
                )
                let fat = BodyGoal.dailyExpectation(
                    previous: previous.fatLb, ratePerWeek: -goal.fatLossLbPerWeek, days: days
                )
                let weight = lean + fat
                return Derived.Modelled(
                    date: row.date, weightLb: weight, leanLb: lean, fatLb: fat,
                    // The percentage is derived from the two expected masses rather than given
                    // a rate of its own: a target ratio and target masses that disagree would
                    // put a day on the right side of one chart and the wrong side of another.
                    fatPct: weight > 0 ? fat / weight * 100 : row.fatPct
                )
            }
        }
        let window = chartWindow(readings: oldestFirst, now: now, calendar: calendar)

        return Derived(
            estimate: estimate,
            latestReading: newest.map { (weightLb: $0.weightLb, fatPct: $0.bodyFatPct) },
            latest: latest,
            modelled: modelled,
            rawWeight: oldestFirst.map { (date: $0.date, weightLb: $0.weightLb) },
            noCompositionReason: modelled.isEmpty
                ? (scans.isEmpty
                    ? "Scale weight as read. No DEXA scan yet, so there is no composition to plot."
                    : "Scale weight as read. No calibration authored for these scans, so there "
                        + "is no composition to plot.")
                : nil,
            expectation: expectation,
            compGoal: compGoal,
            goalNote: goalNote(scans: scans, goal: compGoal, now: now, calendar: calendar),
            trendSuggestion: trendSuggestion,
            window: window
        )
    }

    /// The plotted span: at most `chartWindowDays` back, but no wider than the readings there
    /// actually are.
    ///
    /// **The right edge is always `now`, and the left edge is not always `now - 14`.** Those two
    /// are asymmetric on purpose. A log that stops three days ago should show three days of
    /// nothing at the right — that gap is the fact that you stopped weighing yourself, and
    /// ending the axis at the last reading would hide it. A log that *starts* four days ago has
    /// no such fact to tell: there is nothing to have logged before you began, so an axis held
    /// open to a fortnight is just empty panel, and the trend gets squeezed into a fifth of the
    /// frame.
    ///
    /// The one-day floor is not decoration: two readings on the same morning span zero seconds,
    /// and every x position would divide by it.
    static func chartWindow(
        readings: [ScaleReading], now: Date, calendar: Calendar
    ) -> ClosedRange<Date> {
        let ceiling = calendar.date(byAdding: .day, value: -chartWindowDays, to: now) ?? now
        let end = max(now, readings.last?.date ?? now)
        let start = max(ceiling, readings.first?.date ?? ceiling)
        let floor = calendar.date(byAdding: .day, value: -1, to: end) ?? end
        return min(start, floor)...end
    }

    /// When the target lands at the authored rates, counted from the anchoring scan rather
    /// than from today — the rates are what the plan is judged on, and re-basing the countdown
    /// on every morning's reading would turn a fixed target into one that keeps its distance.
    ///
    /// **One discriminator, and it is `weeksToTarget`.** The first version branched on today's
    /// estimate and computed the date from the scan, so a scan already at target with weight
    /// regained since took neither branch honestly: `weeksToTarget` floors at zero and the note
    /// printed the anchor's own date, months in the past, as the landing date. Anything the
    /// countdown says has to come from the same place the countdown does.
    private static func goalNote(
        scans: [Scan], goal: CompGoal?, now: Date, calendar: Calendar
    ) -> String? {
        guard let goal, let scan = BodyComposition.latestScan(scans) else { return nil }
        let weeks = BodyGoal.weeksToTarget(scan: scan, goal: goal)
        guard weeks > 0 else {
            return String(format: "Target of %.0f%% reached.", goal.targetFatPct)
        }
        guard let anchor = BodyComposition.daysSince(scan.date, to: now, calendar: calendar)
            .flatMap({ calendar.date(byAdding: .day, value: -$0, to: now) }),
            let landing = calendar.date(
                byAdding: .day, value: Int((weeks * 7).rounded()), to: anchor
            )
        else { return nil }
        let end = BodyGoal.projected(
            scan: scan, goal: goal, daysSinceScan: Int((weeks * 7).rounded())
        )
        return String(
            format: "At −%.2f lb fat and +%.2f lb lean a week, %.0f%% lands around %@, "
                + "at about %.0f lb.",
            goal.fatLossLbPerWeek, goal.leanGainLbPerWeek, goal.targetFatPct,
            landingFormatter.string(from: landing), end.weightLb
        )
    }

    private static let landingFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    var body: some View {
        let derived = Self.derive(
            readings: readings,
            scans: plan.plan.metrics.scans,
            calibration: plan.plan.metrics.calibration,
            compGoal: plan.plan.metrics.compGoal
        )
        Screen(title: "Body Comp", subtitle: subtitle) {
            compositionCard(derived)
            calibrationCard(derived.latest)
            InstrumentButton(title: "Log Reading", systemImage: "plus", filled: false) {
                showingEntry = true
            }
            if !readings.isEmpty {
                charts(derived)
            }
            if let suggestion = derived.trendSuggestion {
                trendCard(suggestion)
            }
            if !readings.isEmpty {
                historyCard
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingEntry) {
            ScaleReadingEntrySheet()
        }
        .sheet(item: $editing) { reading in
            ScaleReadingEntrySheet(reading: reading)
        }
    }

    /// The readings, newest first, each one a way back into the sheet that wrote it. There is
    /// no other route to a past morning: a mistyped weight otherwise stays in the model and in
    /// the chart forever, and a day weighed but not logged can only be added from here.
    ///
    /// **Rows are capped until asked for.** `Screen` is a plain `VStack` in a `ScrollView`, not a
    /// lazy stack, so every row here is built on every pass of a body that also runs `derive` —
    /// a year of daily weighing is 365 buttons and 365 `DateFormatter` calls per render. The
    /// chart caps at a fortnight for a different reason; this one is only about the cost.
    private var historyCard: some View {
        let shown = showingAllReadings ? readings : Array(readings.prefix(Self.historyRowLimit))
        return VStack(alignment: .leading, spacing: 0) {
            RuledHeader(title: "Readings", trailing: "\(readings.count)")
                .padding(.bottom, Theme.Space.sm)
            ForEach(Array(shown.enumerated()), id: \.element.persistentModelID) { index, reading in
                if index > 0 {
                    RowRule(inset: 0)
                }
                Button {
                    editing = reading
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Text(Self.historyFormatter.string(from: reading.date))
                            .font(Theme.text(.rowTitle))
                            .foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Text(String(
                            format: "%.1f lb · %.1f%%", reading.weightLb, reading.bodyFatPct
                        ))
                        .font(Theme.text(.detail))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkMuted)
                        Image(systemName: "chevron.right")
                            .font(Theme.text(.tick, weight: .semibold))
                            .foregroundStyle(Theme.inkFaint)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if readings.count > Self.historyRowLimit, !showingAllReadings {
                RowRule(inset: 0)
                Button("Show all \(readings.count)") { showingAllReadings = true }
                    .font(Theme.text(.detail, weight: .semibold))
                    .foregroundStyle(Theme.done)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.md)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }

    /// Rows drawn before "Show all" — a fortnight of daily weighing plus a few missed mornings.
    private static let historyRowLimit = 20

    private static let historyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM"
        return formatter
    }()

    private var subtitle: String? {
        readings.isEmpty ? nil : "\(readings.count) reading\(readings.count == 1 ? "" : "s") logged"
    }

    /// The headline: the model's own numbers, with the raw scale reading stated beside them and
    /// said plainly to be logged rather than used. Absent entirely when there is no estimate —
    /// a card reading "—" would be a fourth way of saying zero.
    /// The card's lines, built as plain strings before any of them reaches a view.
    ///
    /// Not a style choice: interpolating four formatted `Double`s inside a `@ViewBuilder`
    /// defeated the type checker outright ("unable to type-check this expression in reasonable
    /// time"). It is also what makes the copy assertable without rendering anything.
    static func compositionLines(_ derived: Derived) -> (headline: String, detail: String, notes: [String])? {
        guard let estimate = derived.estimate else { return nil }
        let headline = String(format: "%.1f%% body fat", estimate.trueFatPct)
        let detail = String(
            format: "%.1f lb · %.1f lb lean · %.1f lb fat",
            estimate.trueWeightLb, estimate.trueLeanLb, estimate.trueFatLb
        )
        var notes: [String] = []
        if let reading = derived.latestReading {
            notes.append(String(
                format: "Scale read %.1f lb at %.1f%%. Its body-fat number is logged, not used — "
                    + "the estimate comes from your last DEXA scan carried forward.",
                reading.weightLb, reading.fatPct
            ))
        }
        if estimate.stale {
            notes.append(
                "Last scan was \(estimate.daysSinceScan) days ago — the lean figure is an "
                    + "extrapolation by now."
            )
        }
        if estimate.clamped {
            notes.append("Projected lean exceeded body weight and was capped. Time for another scan.")
        }
        if let goalNote = derived.goalNote {
            notes.append(goalNote)
        }
        return (headline, detail, notes)
    }

    @ViewBuilder
    private func compositionCard(_ derived: Derived) -> some View {
        if let lines = Self.compositionLines(derived) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text(lines.headline)
                    .font(Theme.text(.title, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(lines.detail)
                    .font(Theme.text(.rowTitle))
                    .foregroundStyle(Theme.inkMuted)
                ForEach(lines.notes, id: \.self) { note in
                    Text(note)
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Space.md)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
    }

    /// The cross-check, not the headline: what the scale's own body-fat reading corresponds to
    /// under the DEXA offset. Kept because it is what a third scan re-anchors, and because it
    /// is the honest place to show the size of the scale's error.
    @ViewBuilder
    private func calibrationCard(_ correction: BodyCalibration.Correction?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            if let correction {
                switch correction {
                case .uncalibrated(let raw):
                    Text("\(raw, specifier: "%.1f")%")
                        .font(Theme.text(.title, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Uncalibrated — log a reading within 24h of a DEXA scan to correct this.")
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkFaint)
                case .corrected(let raw, let value, let stale):
                    Text("\(value, specifier: "%.1f")%")
                        .font(Theme.text(.title, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(
                        "Raw reading: \(String(format: "%.1f", raw))%"
                            + (stale ? " — calibration is stale" : "")
                    )
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkFaint)
                }
            } else {
                Text("No readings yet")
                    .font(Theme.text(.rowTitle))
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.md)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }

    /// Both trend charts and the single animation clock behind them.
    ///
    /// **Two charts, two scales, never one axis** — a weight in pounds and a body-fat
    /// percentage share nothing but a date range, and plotting them together would invent a
    /// relationship. They share the clock and nothing else.
    ///
    /// One `TimelineView` rather than one each: two schedules is two redraw cadences for one
    /// screen, and the three panels' markers would drift out of step within a minute. It is
    /// paused while the screen is away (`onScreen`) and is not created at all under Reduce
    /// Motion, where both charts render their finished state with no moving parts.
    @ViewBuilder
    private func charts(_ derived: Derived) -> some View {
        let rows = Self.rows(derived)
        let window = derived.window
        if reduceMotion {
            chartStack(rows, window: window, phase: nil)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !onScreen)) { context in
                chartStack(rows, window: window, phase: context.date.timeIntervalSince(started))
            }
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
        }
    }

    /// One chart's worth of plotted values: the real line, the goal line behind it, and the
    /// footnote under the card.
    struct Series {
        let title: String
        let unit: String
        let points: [TrendChart.Point]
        /// The dashed line, drawn: one continuous path at the authored daily rate from the
        /// first reading on the chart.
        let goal: [TrendChart.Point]?
        /// The per-day bar the wash is judged against, never drawn: yesterday's actual plus a
        /// day of the rate. See `series` for why the two are different lines.
        let expected: [TrendChart.Point]?
        /// Which way is progress on this series. Everything here falls except muscle.
        let lowerIsBetter: Bool
        /// Whether a day on this series can be judged at all.
        ///
        /// **False for muscle, and that is not a cop-out.** Lean is the last scan carried
        /// forward at a fixed drift, so it moves 0.0052 lb a day whatever you did, against a
        /// goal asking for 0.021 — the verdict is decided by two constants before the day
        /// starts, and the panel would be red every day forever regardless of training. A
        /// signal that cannot change is not a signal. The dashed target still shows the gap,
        /// which is the honest reading: it is a question for the next DEXA, not for today.
        let judgeable: Bool
        let note: String?
    }

    /// How a row of the chart stack is laid out. A pair is two charts on one line, at half
    /// width and two thirds the height.
    ///
    /// **Muscle and fat are a pair because they are one trade.** A recomp moves them in
    /// opposite directions at the same time, and the body-fat percentage above can sit
    /// perfectly still while it happens — the ratio does not move if both sides move together.
    /// Side by side, "the top one is climbing and the bottom one is falling" is the whole
    /// story in one glance. Stacked full-width they read as two unrelated trends.
    enum Row: Identifiable {
        case full(Series)
        case pair(Series, Series)

        var id: String {
            switch self {
            case .full(let one): return one.title
            case .pair(let left, let right): return left.title + "|" + right.title
            }
        }
    }

    /// The charts in the order and shape they are drawn, built once outside the `TimelineView`
    /// so a 30fps redraw re-plots nothing — the same reason `derive` is called once per render.
    static func rows(_ derived: Derived) -> [Row] {
        let series = Self.series(derived)
        // No composition to model: one raw-weight chart, nothing to pair it with.
        guard series.count == 4 else { return series.map(Row.full) }
        return [.full(series[0]), .full(series[1]), .pair(series[2], series[3])]
    }

    /// The four series, flat. `rows` decides how they sit on the screen; this decides what they
    /// contain, and the two are separate so the numbers are testable without a layout.
    ///
    /// **Lean is a straight line and that is the model, not a bug.** `BodyComposition` takes
    /// lean from the last DEXA carried forward at a fitted drift, so every day's scale wobble
    /// lands in weight and therefore in fat. The scale's own muscle number is not mixed in:
    /// it saw 18% of the 2.21 lb of lean the two scans actually measured, so rescaling it to
    /// fit would multiply its noise about fivefold. What the chart is for is the *gap* to the
    /// goal line — when that opens up, the answer is a third scan, not a livelier line.
    ///
    /// A consequence worth reading off the pair: because lean only moves at the drift, the fat
    /// chart carries every pound the scale moves. That is the model being honest about which
    /// of the two numbers a bathroom scale can actually see.
    static func series(_ derived: Derived) -> [Series] {
        // The window is applied here rather than in `derive` so the expectations above are
        // built from the whole log — the oldest reading on the chart keeps the reading before
        // it as its anchor instead of being judged against itself.
        let visible = derived.modelled.filter { derived.window.contains($0.date) }
        let expectedRows = derived.expectation.map { all in
            zip(derived.modelled, all)
                .filter { derived.window.contains($0.0.date) }
                .map { $0.1 }
        }
        func points(_ value: (Derived.Modelled) -> Double) -> [TrendChart.Point] {
            visible.map { TrendChart.Point(date: $0.date, value: value($0)) }
        }
        // `zip` rather than a shared index space: two arrays indexed by one integer mispair
        // silently when the shorter one is the goal, and trap when it is the longer.
        func expected(_ value: (Derived.Modelled) -> Double) -> [TrendChart.Point]? {
            expectedRows.map { series in
                zip(visible, series).map { TrendChart.Point(date: $0.date, value: value($1)) }
            }
        }

        // **The drawn line and the judged bar are two different things, and this is the one
        // place that matters.**
        //
        // The dashed line was originally the per-day bar itself, drawn as a tick from each
        // reading to the next day's target. Those ticks cannot join up: every one of them
        // starts at an *actual* reading, and the previous one ended at a target that reading
        // missed, so consecutive ticks are offset by exactly the amount the day was off. Broken
        // dashes are the honest picture of a bar that re-anchors daily, and they read as a
        // rendering fault.
        //
        // So the line is now the plan: from the first reading on the chart, at the authored
        // rate per day, continuous. Above it is behind, below it is ahead, and the gap to it is
        // cumulative drift — the thing a goal line is for. The wash stays per-day against
        // `expected`, because "was today a good day" and "am I ahead of plan overall" are
        // different questions and a chart with room for both should answer both.
        let anchor = visible.first
        func path(_ value: (Derived.Modelled) -> Double, _ rate: (CompGoal) -> Double)
            -> [TrendChart.Point]? {
            guard let goal = derived.compGoal, let anchor else { return nil }
            let start = value(anchor)
            return visible.map { row in
                let days = row.date.timeIntervalSince(anchor.date) / 86400
                return TrendChart.Point(date: row.date, value: start + rate(goal) / 7 * days)
            }
        }
        /// Body fat's path is derived from the two mass paths rather than given a rate of its
        /// own, for the same reason the daily bar is: a target ratio and target masses that
        /// disagree would put a day on the right side of one chart and the wrong side of
        /// another.
        func fatPctPath() -> [TrendChart.Point]? {
            guard let fat = path({ $0.fatLb }, { -$0.fatLossLbPerWeek }),
                  let lean = path({ $0.leanLb }, { $0.leanGainLbPerWeek })
            else { return nil }
            return zip(fat, lean).map { fat, lean in
                let weight = fat.value + lean.value
                return TrendChart.Point(
                    date: fat.date, value: weight > 0 ? fat.value / weight * 100 : 0
                )
            }
        }
        guard !visible.isEmpty else {
            // No scan or no calibration, so there is no composition to plot. Weight still is:
            // it is the one number the scale is trusted on, raw bias and all, and a trend
            // cancels a constant bias anyway.
            return [Series(
                title: "Weight",
                unit: "lb",
                points: derived.rawWeight
                    .filter { derived.window.contains($0.date) }
                    .map { .init(date: $0.date, value: $0.weightLb) },
                goal: nil,
                expected: nil,
                lowerIsBetter: true,
                judgeable: true,
                note: derived.noCompositionReason
            )]
        }
        return [
            Series(
                title: "Weight", unit: "lb", points: points(\.weightLb),
                // Weight's own path is fat + lean, never a rate of its own — the scale moves by
                // the net of the two, which is the number that surprises people on a recomp.
                goal: path({ $0.weightLb }, { $0.leanGainLbPerWeek - $0.fatLossLbPerWeek }),
                expected: expected(\.weightLb),
                lowerIsBetter: true, judgeable: true,
                note: "Scale weight less its measured bias."
            ),
            Series(
                title: "Body fat", unit: "%", points: points(\.fatPct), goal: fatPctPath(),
                expected: expected(\.fatPct),
                lowerIsBetter: true, judgeable: true,
                note: "The ratio. On a good week it barely moves — the two charts below are "
                    + "where the trade shows."
            ),
            Series(
                title: "Muscle", unit: "lb", points: points(\.leanLb),
                goal: path({ $0.leanLb }, { $0.leanGainLbPerWeek }),
                expected: expected(\.leanLb),
                // The one series that climbs, and the one no day can be judged on.
                lowerIsBetter: false, judgeable: false,
                note: "Projected from your last scan at the measured rate — it does not move "
                    + "with the scale. The gap to the goal line is what a new scan settles."
            ),
            Series(
                title: "Fat", unit: "lb", points: points(\.fatLb),
                goal: path({ $0.fatLb }, { -$0.fatLossLbPerWeek }),
                expected: expected(\.fatLb),
                lowerIsBetter: true, judgeable: true,
                note: "Weight less projected muscle, so every pound the scale moves lands here."
            ),
        ]
    }

    private func chartStack(_ rows: [Row], window: ClosedRange<Date>, phase: Double?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            ForEach(rows) { row in
                switch row {
                case .full(let one):
                    chart(one, window: window, phase: phase, compact: false)
                case .pair(let left, let right):
                    // `.top` rather than the default: the two panels are the same height by
                    // construction, and an equal-height row that centres itself moves both if
                    // one ever isn't.
                    HStack(alignment: .top, spacing: Theme.Space.md) {
                        chart(left, window: window, phase: phase, compact: true)
                        chart(right, window: window, phase: phase, compact: true)
                    }
                    // The pair's notes are dropped from the panels (half a phone's width is no
                    // place for three lines of prose) and stated once underneath instead.
                    Text(
                        "Muscle is a projection from your last scan; fat is what is left after "
                            + "it. Dashes are each day's own target — "
                            + Self.goalRateSentence(plan.plan.metrics.compGoal)
                            + ", from the first day shown. Green means that day moved toward "
                            + "its own target, red away — fat only, since muscle is a "
                            + "projection and no single day can move it."
                    )
                    .font(Theme.text(.tick))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func chart(
        _ series: Series, window: ClosedRange<Date>, phase: Double?, compact: Bool
    ) -> some View {
        TrendChart(
            title: series.title, unit: series.unit, points: series.points, goal: series.goal,
            expected: series.expected, lowerIsBetter: series.lowerIsBetter,
            judgeable: series.judgeable, window: window,
            note: compact ? nil : series.note, phase: phase, compact: compact
        )
    }

    /// "−1.00 lb of fat and +0.15 lb of muscle a week" — the rates spelled out where the pair's
    /// dashes are, since a goal mark with no number beside it is a mood.
    static func goalRateSentence(_ goal: CompGoal?) -> String {
        guard let goal else { return "your authored rates" }
        return String(
            format: "−%.2f lb of fat and +%.2f lb of muscle a week",
            goal.fatLossLbPerWeek, goal.leanGainLbPerWeek
        )
    }

    private func trendCard(_ suggestion: TrendCorrection.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(suggestion.reason)
                .font(Theme.text(.rowTitle))
                .foregroundStyle(Theme.ink)
            Text("Suggested: \(suggestion.deltaKcal > 0 ? "+" : "")\(suggestion.deltaKcal) kcal/day")
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.md)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// Manual entry for a scale reading. Only weight and body fat are required — the other eleven
/// fields on `ScaleReading` are optional, because someone typing this at 8am shouldn't be
/// blocked on numbers a cheap scale doesn't even report.
///
/// One sheet writes and edits: passing a `reading` prefills every field, saves back into that
/// row rather than inserting a second one, and offers to delete it. A morning missed and typed
/// in on Wednesday belongs on Monday's date — the charts plot a reading at its own date, so a
/// backdated entry landing on today would draw the wrong slope twice, once where it did not
/// happen and once where it did not.
struct ScaleReadingEntrySheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// The row being edited, or nil when this is a new reading.
    let reading: ScaleReading?

    @State private var confirmingDelete = false

    @State private var date: Date
    @State private var weightLb: String
    @State private var bodyFatPct: String

    @State private var bmiPct: String
    @State private var fatFreeWeightLb: String
    @State private var subcutaneousFatPct: String
    @State private var visceralFat: String
    @State private var bodyWaterPct: String
    @State private var skeletalMusclePct: String
    @State private var boneMassLb: String
    @State private var bmrKcal: String
    @State private var muscleMassLb: String
    @State private var proteinPct: String
    @State private var metabolicAge: String

    init(reading: ScaleReading? = nil) {
        self.reading = reading
        _date = State(initialValue: reading?.date ?? .now)
        _weightLb = State(initialValue: Self.field(reading?.weightLb))
        _bodyFatPct = State(initialValue: Self.field(reading?.bodyFatPct))
        _bmiPct = State(initialValue: Self.field(reading?.bmiPct))
        _fatFreeWeightLb = State(initialValue: Self.field(reading?.fatFreeWeightLb))
        _subcutaneousFatPct = State(initialValue: Self.field(reading?.subcutaneousFatPct))
        _visceralFat = State(initialValue: Self.field(reading?.visceralFat))
        _bodyWaterPct = State(initialValue: Self.field(reading?.bodyWaterPct))
        _skeletalMusclePct = State(initialValue: Self.field(reading?.skeletalMusclePct))
        _boneMassLb = State(initialValue: Self.field(reading?.boneMassLb))
        _bmrKcal = State(initialValue: Self.field(reading?.bmrKcal))
        _muscleMassLb = State(initialValue: Self.field(reading?.muscleMassLb))
        _proteinPct = State(initialValue: Self.field(reading?.proteinPct))
        _metabolicAge = State(initialValue: Self.field(reading?.metabolicAge))
    }

    /// An absent number is an empty field, never a "0" the person then has to clear.
    ///
    /// **A present one has to survive the round trip.** The obvious `"%.1f"` is a display
    /// format, and this text is what `save` parses back: opening a reading logged at 183.46 lb
    /// and tapping Save with nothing touched would rewrite it to 183.5, silently, on every field
    /// at once. A tenth is printed as a tenth; anything finer prints in full.
    static func field(_ value: Double?) -> String {
        guard let value else { return "" }
        let tenths = (value * 10).rounded() / 10
        return value == tenths ? String(format: "%.1f", value) : String(value)
    }

    static func field(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }

    /// What an optional field saves as. Cleared means cleared, but a field that no longer parses
    /// keeps what was stored: a decimal pad can produce "1.2.3" and a hardware keyboard anything
    /// at all, and silently dropping a logged number on a typo is the one outcome nobody asked
    /// for. The two required fields disable Save instead, which is the loud version of this.
    static func optional(_ text: String, keeping stored: Double?) -> Double? {
        text.isEmpty ? nil : Double(text) ?? stored
    }

    static func optional(_ text: String, keeping stored: Int?) -> Int? {
        text.isEmpty ? nil : Int(text) ?? stored
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Required") {
                    DatePicker(
                        "Date", selection: $date, in: ...Date.now, displayedComponents: .date
                    )
                    TextField("Weight (lb)", text: $weightLb).keyboardType(.decimalPad)
                    TextField("Body fat %", text: $bodyFatPct).keyboardType(.decimalPad)
                }
                Section("Optional") {
                    TextField("BMI", text: $bmiPct).keyboardType(.decimalPad)
                    TextField("Fat-free weight (lb)", text: $fatFreeWeightLb).keyboardType(.decimalPad)
                    TextField("Subcutaneous fat %", text: $subcutaneousFatPct).keyboardType(.decimalPad)
                    TextField("Visceral fat", text: $visceralFat).keyboardType(.numberPad)
                    TextField("Body water %", text: $bodyWaterPct).keyboardType(.decimalPad)
                    TextField("Skeletal muscle %", text: $skeletalMusclePct).keyboardType(.decimalPad)
                    TextField("Bone mass (lb)", text: $boneMassLb).keyboardType(.decimalPad)
                    TextField("BMR (kcal)", text: $bmrKcal).keyboardType(.numberPad)
                    TextField("Muscle mass (lb)", text: $muscleMassLb).keyboardType(.decimalPad)
                    TextField("Protein %", text: $proteinPct).keyboardType(.decimalPad)
                    TextField("Metabolic age", text: $metabolicAge).keyboardType(.numberPad)
                }
                if reading != nil {
                    Section {
                        Button("Delete Reading", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            .navigationTitle(reading == nil ? "Log Reading" : "Edit Reading")
            .dismissKeyboardToolbar()
            .confirmationDialog(
                "Delete this reading?", isPresented: $confirmingDelete, titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) { delete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The morning goes from the charts and from the trend suggestion with it.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(Double(weightLb) == nil || Double(bodyFatPct) == nil)
                }
            }
        }
    }

    /// What the row's `date` becomes. A picker set to date components alone carries the time it
    /// started with, so the rules are: a new reading on today is stamped now, a new reading on
    /// an earlier day sits at the day the picker names, and an edit that leaves the day alone
    /// keeps the time it was already logged at — retyping a weight should not restamp the
    /// morning it was taken.
    ///
    /// A backdated row therefore carries *today's* clock time on that earlier day — Monday at
    /// 21:40 for a Monday morning typed in on Wednesday evening. Every consumer either sorts or
    /// truncates to the day, so it changes nothing today; a consumer that ever cares about the
    /// time of day would need this fixed rather than assumed.
    static func stamp(
        picked: Date, existing: Date?, now: Date = .now, calendar: Calendar = .current
    ) -> Date {
        if let existing, calendar.isDate(existing, inSameDayAs: picked) { return existing }
        return LogStore.stamp(on: picked, now: now)
    }

    private func save() {
        guard let weight = Double(weightLb), let fat = Double(bodyFatPct) else { return }
        let stamp = Self.stamp(picked: date, existing: reading?.date)
        // An edit writes back into the row the charts already plot; `source` is left alone,
        // because who typed it does not change when a number on it is corrected.
        let row = reading ?? ScaleReading(
            date: stamp, weightLb: weight, bodyFatPct: fat, source: "manual"
        )
        row.date = stamp
        row.weightLb = weight
        row.bodyFatPct = fat
        row.bmiPct = Self.optional(bmiPct, keeping: row.bmiPct)
        row.fatFreeWeightLb = Self.optional(fatFreeWeightLb, keeping: row.fatFreeWeightLb)
        row.subcutaneousFatPct = Self.optional(subcutaneousFatPct, keeping: row.subcutaneousFatPct)
        row.visceralFat = Self.optional(visceralFat, keeping: row.visceralFat)
        row.bodyWaterPct = Self.optional(bodyWaterPct, keeping: row.bodyWaterPct)
        row.skeletalMusclePct = Self.optional(skeletalMusclePct, keeping: row.skeletalMusclePct)
        row.boneMassLb = Self.optional(boneMassLb, keeping: row.boneMassLb)
        row.bmrKcal = Self.optional(bmrKcal, keeping: row.bmrKcal)
        row.muscleMassLb = Self.optional(muscleMassLb, keeping: row.muscleMassLb)
        row.proteinPct = Self.optional(proteinPct, keeping: row.proteinPct)
        row.metabolicAge = Self.optional(metabolicAge, keeping: row.metabolicAge)
        if reading == nil { context.insert(row) }
        try? context.save()
        dismiss()
    }

    private func delete() {
        guard let reading else { return }
        context.delete(reading)
        try? context.save()
        dismiss()
    }
}
