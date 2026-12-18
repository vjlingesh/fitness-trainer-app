import SwiftUI

/// A trend line drawn by hand rather than by Swift Charts, so the draw-on, the goal ticks, the
/// per-day verdict wash and the marker can all be functions of one clock rather than four
/// animations arguing with each other.
///
/// **Ink, not luminance.** This began as a cyan line under two blurred glow passes, over an area
/// fill, with twenty drifting motes along it and a sheen travelling round the panel border — on
/// a series spanning 0.3 lb, which drew a mountain range out of scale noise, in the only colour
/// on the screen that belonged to no other part of the app. The line is `Theme.ink` now, the
/// same white as every figure beside it, 1.4pt, with round joins and a monotone-cubic curve
/// through the points rather than mitred corners.
///
/// **The only colour is the verdict**, and it is a wash under the line rather than the line
/// itself: `Theme.chartAhead` where a day moved toward its goal, `Theme.chartBehind` where it
/// moved away. Both are confined to this file by `DesignSystemTests`.
///
/// `phase` is seconds since the section appeared, or nil under Reduce Motion. Nil renders the
/// finished chart: full line, no pulse.
struct TrendChart: View {
    struct Point {
        let date: Date
        let value: Double
    }

    let title: String
    /// "lb" or "%" — see `label(_:)`, which is the only place the two are set differently.
    let unit: String
    /// Oldest first, already windowed by the caller. Fewer than two is the degenerate case and
    /// is drawn as text, not as a chart.
    let points: [Point]
    /// The plan, drawn: one continuous dashed line at the authored daily rate from the first
    /// reading on the chart. Index-aligned with `points`.
    let goal: [Point]?
    /// The per-day bar the wash is judged against — yesterday's actual plus a day of the rate —
    /// index-aligned with `points` and **never drawn**.
    ///
    /// It was drawn once, as a tick from each reading to the next day's target, and those ticks
    /// cannot join up: each starts at an actual reading and the one before it ended at a target
    /// that reading missed. The offset between them *is* the miss, which is honest and reads as
    /// a broken line. The two questions are separate, so the two lines are: the dashes say "am I
    /// ahead of plan", the colour says "was today a good day".
    let expected: [Point]?
    /// Which direction is progress. Weight, body fat and fat mass fall; muscle rises. Without
    /// it the wash under the muscle chart would be red on exactly the days that went well.
    var lowerIsBetter = true
    /// Whether to wash the days green and red at all. See `Series.judgeable`: a projection is
    /// not a measurement, and colouring it says something about a day it cannot know.
    var judgeable = true
    /// The plotted span — at most a rolling fortnight, ending today, and no wider than the log
    /// actually is. A reading sits at its own date, so a gap in logging reads as a gap rather
    /// than being closed up by even spacing. `BodyCompView.chartWindow` decides it.
    let window: ClosedRange<Date>
    /// One line under the plot saying what the series actually is.
    let note: String?
    let phase: Double?
    /// Half width, in a pair. Shorter plot, tighter padding, no date row.
    var compact = false

    private static let plotHeight: CGFloat = 96
    private static let compactPlotHeight: CGFloat = 64
    private var height: CGFloat { compact ? Self.compactPlotHeight : Self.plotHeight }

    private static let inset: CGFloat = 10
    private static let compactInset: CGFloat = 6
    private static let drawInSeconds = 0.9

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            RuledHeader(title: title, trailing: points.last.map { label($0.value) })
            if points.count < 2 {
                sparse
            } else {
                HStack(alignment: .top, spacing: compact ? Theme.Space.xs : Theme.Space.sm) {
                    scale
                    Canvas { context, size in draw(&context, size: size) }
                        .frame(height: height)
                }
                if !compact {
                    dates
                }
            }
            if let note {
                Text(note)
                    .font(Theme.text(.tick))
                    .foregroundStyle(Theme.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(compact ? Theme.Space.sm : Theme.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.rule, lineWidth: 1)
        }
    }

    /// "157.0 lb" and "26.2%" — a percent sign sits against its number, a unit word does not.
    /// A compact panel drops the unit word: the axis labels and the pair's caption carry it.
    ///
    /// It carries the axis's own decimals rather than a fixed one: a lean series framed at
    /// 114.400–114.500 with "114.5 lb" printed over it disagrees with its own axis, which is the
    /// same "nothing is moving" reading the fixed decimal gave the ticks.
    private func label(_ value: Double) -> String {
        let number = String(format: "%.\(tickDecimals)f", value)
        if unit == "%" { return number + unit }
        return compact ? number : number + " " + unit
    }

    /// One reading is not a trend, and an empty animated frame would read as a broken chart
    /// rather than as a deliberate "nothing to draw yet".
    private var sparse: some View {
        HStack(spacing: Theme.Space.sm) {
            Circle().fill(Theme.ink).frame(width: 6, height: 6)
            Text("One reading in the last fortnight — no trend yet.")
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.xs)
    }

    private var scale: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(String(format: "%.\(tickDecimals)f", bounds.hi))
            Spacer(minLength: 0)
            Text(String(format: "%.\(tickDecimals)f", bounds.lo))
        }
        .font(Theme.text(.tick))
        .monospacedDigit()
        .foregroundStyle(Theme.inkFaint)
        .frame(height: height)
    }

    /// The window's ends, not the data's — though with a log younger than a fortnight the two
    /// coincide, because the window shrinks to fit. What they must not do is disagree: labelling
    /// the axis with the first and last reading while drawing it over a fixed fortnight printed
    /// "5 Sep — 7 Sep" under a line covering a fifth of the frame.
    private var dates: some View {
        HStack(spacing: Theme.Space.sm) {
            Text(Self.day.string(from: window.lowerBound))
            Spacer(minLength: 0)
            Text(Self.day.string(from: window.upperBound))
        }
        .font(Theme.text(.tick))
        .foregroundStyle(Theme.inkFaint)
    }

    /// A flat series has no range to divide by, so it is given one and sits mid-frame rather
    /// than dividing by zero or collapsing onto the bottom rule. Spans the drawn plan too, or a
    /// fortnight off it would put the line it is being judged against off-frame.
    var bounds: (lo: Double, hi: Double) {
        let values = points.map(\.value) + (goal?.map(\.value) ?? [])
        let lo = values.min() ?? 0
        let hi = values.max() ?? 0
        return hi - lo < 0.02 ? (lo - 0.05, hi + 0.05) : (lo, hi)
    }

    /// How many decimals the axis labels carry. A muscle series climbing 0.15 lb a week printed
    /// "157.0" against "157.0" — the same number at both ends of the frame, so a real climb read
    /// as a flat line. The span decides: tighter frame, finer ticks.
    var tickDecimals: Int {
        let span = bounds.hi - bounds.lo
        if span < 0.2 { return 3 }
        if span < 2 { return 2 }
        return 1
    }

    /// Draw-on progress, 0...1 over `drawInSeconds`, eased out. A nil phase is 1 — under
    /// Reduce Motion the chart is simply finished.
    private static func progress(_ phase: Double?) -> Double {
        guard let phase else { return 1 }
        let elapsed = min(max(phase / drawInSeconds, 0), 1)
        return 1 - pow(1 - elapsed, 3)
    }

    /// Did this reading land on the right side of its own goal? Nil where there is no goal to
    /// judge against, and for the first reading, which has nothing before it.
    func ahead(_ index: Int) -> Bool? {
        guard judgeable, let expected, index > 0, index < expected.count else { return nil }
        let slack = 0.0001  // exactly on target is on target, not behind it
        return lowerIsBetter
            ? points[index].value <= expected[index].value + slack
            : points[index].value >= expected[index].value - slack
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        guard points.count > 1 else { return }
        let (lo, hi) = bounds
        let span = hi - lo
        let inset = compact ? Self.compactInset : Self.inset
        let plot = CGRect(
            x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2
        )

        let start = window.lowerBound.timeIntervalSinceReferenceDate
        let finish = window.upperBound.timeIntervalSinceReferenceDate
        let axis = max(finish - start, 1)
        func place(_ date: Date, _ value: Double) -> CGPoint {
            let fraction = (date.timeIntervalSinceReferenceDate - start) / axis
            return CGPoint(
                x: plot.minX + plot.width * CGFloat(min(max(fraction, 0), 1)),
                y: plot.maxY - plot.height * CGFloat((value - lo) / span)
            )
        }
        let plotted = points.map { place($0.date, $0.value) }

        // The two rules the axis labels name. Faint: they orient, they do not compete.
        for y in [plot.minY, plot.maxY] {
            var rule = Path()
            rule.move(to: CGPoint(x: 0, y: y))
            rule.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(rule, with: .color(Theme.rule), lineWidth: 1)
        }

        let tangents = Self.monotoneTangents(plotted)
        func curve(from index: Int, into path: inout Path) {
            let (from, to) = (plotted[index], plotted[index + 1])
            let run = (to.x - from.x) / 3
            path.addCurve(
                to: to,
                control1: CGPoint(x: from.x + run, y: from.y + run * tangents[index]),
                control2: CGPoint(x: to.x - run, y: to.y - run * tangents[index + 1])
            )
        }

        var line = Path()
        line.move(to: plotted[0])
        for index in 0..<(plotted.count - 1) { curve(from: index, into: &line) }

        // The draw-on is a clip that widens, not a second path: the line's own geometry is
        // never touched, so nothing about the plotted values depends on the animation.
        let progress = Self.progress(phase)
        var revealed = context
        revealed.clip(
            to: Path(CGRect(x: 0, y: 0, width: size.width * CGFloat(progress), height: size.height))
        )

        // One wash per segment, coloured by whether that day beat its own goal. Segment by
        // segment rather than one area in one colour, because the question the chart answers is
        // per-day: a fortnight that went well apart from Tuesday should show a red Tuesday, not
        // an average.
        for index in 0..<(plotted.count - 1) {
            guard let ahead = ahead(index + 1) else { continue }
            var band = Path()
            band.move(to: plotted[index])
            curve(from: index, into: &band)
            band.addLine(to: CGPoint(x: plotted[index + 1].x, y: plot.maxY))
            band.addLine(to: CGPoint(x: plotted[index].x, y: plot.maxY))
            band.closeSubpath()
            let tint = ahead ? Theme.chartAhead : Theme.chartBehind
            revealed.fill(band, with: .linearGradient(
                Gradient(stops: [
                    .init(color: tint.opacity(0.30), location: 0),
                    .init(color: tint.opacity(0.07), location: 0.6),
                    .init(color: tint.opacity(0), location: 1),
                ]),
                startPoint: CGPoint(x: 0, y: plot.minY),
                endPoint: CGPoint(x: 0, y: plot.maxY)
            ))
        }

        // The plan: one continuous dashed line, curved by the same rule as the real one so the
        // two read as the same kind of object. It starts on the first reading — the plan is
        // "from here, at this rate", so anywhere else would be claiming you were already behind
        // on the day the chart begins.
        if let goal, goal.count == points.count {
            let marks = goal.map { place($0.date, $0.value) }
            let goalTangents = Self.monotoneTangents(marks)
            var plan = Path()
            plan.move(to: marks[0])
            for index in 0..<(marks.count - 1) {
                let (from, to) = (marks[index], marks[index + 1])
                let run = (to.x - from.x) / 3
                plan.addCurve(
                    to: to,
                    control1: CGPoint(x: from.x + run, y: from.y + run * goalTangents[index]),
                    control2: CGPoint(x: to.x - run, y: to.y - run * goalTangents[index + 1])
                )
            }
            revealed.stroke(
                plan, with: .color(Theme.inkFaint.opacity(0.85)),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3])
            )
        }

        revealed.stroke(
            line, with: .color(Theme.ink),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        )

        // Today's reading, marked outside the clip so it arrives with the line rather than
        // being revealed by it.
        let last = plotted[plotted.count - 1]
        let arrival = min(max((progress - 0.82) / 0.18, 0), 1)
        guard arrival > 0 else { return }
        let pulse = phase.map { 0.5 + 0.5 * sin($0 * 1.5) } ?? 0.5
        let halo = 3.0 + 1.2 * pulse
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 2.5))
            layer.fill(
                Path(ellipseIn: CGRect(
                    x: last.x - halo, y: last.y - halo, width: halo * 2, height: halo * 2
                )),
                with: .color(Theme.ink.opacity((0.22 + 0.14 * pulse) * arrival))
            )
        }
        context.fill(
            Path(ellipseIn: CGRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4)),
            with: .color(Theme.ink.opacity(arrival))
        )
    }

    /// Fritsch–Carlson tangents, so the curve through the points is smooth **and cannot
    /// overshoot them**.
    ///
    /// Plain Catmull–Rom was the obvious choice and it invents readings: three points forming a
    /// local minimum get a curve that dips below the lowest of them, so a body-fat chart shows a
    /// day at a value that was never measured. The monotone filter caps each tangent at three
    /// times the smaller neighbouring slope, which is the condition that keeps every segment
    /// inside its own endpoints.
    static func monotoneTangents(_ points: [CGPoint]) -> [CGFloat] {
        let count = points.count
        guard count > 1 else { return [0] }
        var slopes: [CGFloat] = []
        for index in 0..<(count - 1) {
            let run = points[index + 1].x - points[index].x
            slopes.append(run > 0 ? (points[index + 1].y - points[index].y) / run : 0)
        }
        var tangents = [CGFloat](repeating: 0, count: count)
        tangents[0] = slopes[0]
        tangents[count - 1] = slopes[count - 2]
        for index in 1..<(count - 1) {
            // A turning point gets a flat tangent: that is what stops the curve rounding over
            // the top of a peak and reading as a value higher than anything measured.
            tangents[index] = slopes[index - 1] * slopes[index] <= 0
                ? 0
                : (slopes[index - 1] + slopes[index]) / 2
        }
        for index in 0..<(count - 1) where slopes[index] != 0 {
            let alpha = tangents[index] / slopes[index]
            let beta = tangents[index + 1] / slopes[index]
            let magnitude = alpha * alpha + beta * beta
            if magnitude > 9 {
                let tau = 3 / magnitude.squareRoot()
                tangents[index] = tau * alpha * slopes[index]
                tangents[index + 1] = tau * beta * slopes[index]
            }
        }
        return tangents
    }
}
