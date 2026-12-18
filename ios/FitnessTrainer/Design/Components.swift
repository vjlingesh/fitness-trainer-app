import SwiftUI
import UIKit

/// The vocabulary every screen is built from. Structure comes from alignment and hairlines,
/// so there are no nested containers here — one card per screen at most.

/// A section label with a hairline running to the right edge.
///
/// The label never wraps. It is small caps with tracking and is documented as never carrying
/// more than three words, so a second line is always the layout failing rather than the copy
/// being long — "CORRECTED BODY FAT" broke over two lines on Body Comp and pushed the chart
/// down with it. `fixedSize` gives the title its intrinsic width and the hairline, which is the
/// only flexible thing in the row, gives up the space instead.
struct RuledHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Text(title)
                .labelStyleSmallCaps()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Rectangle()
                .fill(Theme.rule)
                .frame(height: 1)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
            if let trailing {
                Text(trailing)
                    .font(Theme.figure(11, weight: .semibold))
                    .foregroundStyle(Theme.inkFaint)
                    // Same rule as the title, and for the same reason: in a half-width panel
                    // "114.5 lb" wrapped onto a second line, which made one chart of a pair
                    // taller than the other. The hairline gives up the space instead.
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// A segmented bar: filled blocks for what's done, hollow for what's owed. Used for muscle
/// coverage and for macro targets — the same shape means the same kind of quantity.
struct SegmentMeter: View {
    let done: Int
    let total: Int
    var height: CGFloat = 6
    var tint: Color = Theme.accent

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(index < done ? tint : Theme.inert)
                    .frame(height: height)
            }
        }
    }
}

/// A continuous bar for quantities that aren't countable (grams, calories).
struct RatioMeter: View {
    let value: Double
    let target: Double
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { geometry in
            let fraction = target > 0 ? min(max(value / target, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.inert)
                Capsule()
                    .fill(tint)
                    .frame(width: max(2, geometry.size.width * fraction))
            }
        }
        .frame(height: 4)
    }
}

/// The tick box used for supplements, meals and sessions. Square, because a checkmark in a
/// circle is every other app.
struct TickBox: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(isOn ? Theme.done : Theme.rule, lineWidth: 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isOn ? Theme.done : .clear)
            )
            .overlay {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(Theme.text(.micro, weight: .bold))
                        .foregroundStyle(Theme.canvas)
                }
            }
            .frame(width: 22, height: 22)
            .animation(Theme.settle, value: isOn)
    }
}

/// One tickable line: box, title, a quiet detail line, and an optional right-aligned figure.
struct TickRow: View {
    let isOn: Bool
    let title: String
    var detail: String?
    var note: String?
    var figure: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Space.md) {
                TickBox(isOn: isOn)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.text(.rowTitle, weight: .medium))
                        .foregroundStyle(isOn ? Theme.inkMuted : Theme.ink)
                        .strikethrough(isOn, color: Theme.inkFaint)
                    if let detail {
                        Text(detail)
                            .font(Theme.text(.detail))
                            .foregroundStyle(Theme.inkFaint)
                    }
                    if let note {
                        Text(note)
                            .font(Theme.text(.caption))
                            .foregroundStyle(Theme.accentText)
                    }
                }
                Spacer(minLength: Theme.Space.sm)
                if let figure {
                    Text(figure)
                        .font(Theme.figure(13))
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            .padding(.vertical, Theme.Space.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One line of the day: the clock time in a left gutter, the entry beside it. A pinned
/// time — a booked class — is set in ink and semibold, since it's the one thing on the
/// screen that can't be moved: the studio decided it. A `moved` time is also fixed, but the
/// user decided it, and the two are opposite claims — `PlannedEvent` keeps `settled` and
/// `moved` as separate flags for exactly this reason, warning that "one predicate answering
/// two questions has bitten this codebase repeatedly." So `moved` gets its own mark: still
/// semibold (fixed, not the plan's default placement), but on `inkMuted` rather than `ink`,
/// so the two read as related — both certain — without reading as the same thing. Neither
/// costs the row anything: same text, same column width, only weight and colour change.
struct TimelineEntry<Content: View>: View {
    let time: String
    var pinned: Bool = false
    var moved: Bool = false
    /// Tapping the time edits when this happens. Optional because the markers — waking,
    /// wind-down, lights out — are not retimable and must not look it.
    var onTapTime: (() -> Void)?
    @ViewBuilder var content: Content

    /// The gutter scales with the type it holds. `Theme.figure` routes through
    /// `UIFontMetrics`, so the font grew with Dynamic Type while a raw 44 did not — and
    /// "7:30 AM" is seven monospaced characters, which already wrapped at the default size
    /// and degraded toward one character per line at the accessibility sizes. That is the
    /// same failure the `VStack` below absorbs for a different cause; this constant just
    /// wasn't scaled with it. 52 is what the longest label actually needs at 12pt.
    @ScaledMetric(relativeTo: .body) private var gutter: CGFloat = 52

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            timeLabel
            // Stacked, not laid bare into the HStack. `content` is a `@ViewBuilder`, so a
            // caller returning two views hands over a tuple — and an unwrapped tuple becomes
            // two more *horizontal* children beside the time column. That shipped once: a
            // class row with a "Did something else" action below it squeezed the title to one
            // character per line and broke "4:10 PM" across two rows. Wrapping here means no
            // caller has to remember, and a row can grow a second line for free.
            VStack(alignment: .leading, spacing: 0) {
                content
            }
        }
    }

    @ViewBuilder
    private var timeLabel: some View {
        let text = Text(time)
            .font(Theme.figure(12, weight: pinned || moved ? .semibold : .regular))
            .foregroundStyle(pinned ? Theme.ink : (moved ? Theme.inkMuted : Theme.inkFaint))
            .frame(width: gutter, alignment: .leading)

        if let onTapTime {
            // The label is only as wide as `gutter`; the tap target needs to be at least
            // 44pt tall too, so `minHeight` pads it out below without shifting the
            // top-aligned text that the plain (non-tappable) rows also use.
            Button(action: onTapTime) {
                text
                    .padding(.top, Theme.Space.md + 2)
                    .frame(minHeight: 44, alignment: .top)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            text.padding(.top, Theme.Space.md + 2)
        }
    }
}

/// A line that marks a moment rather than a task — waking, winding down, lights out.
struct MarkerRow: View {
    let title: String
    var detail: String?
    var systemImage: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Image(systemName: systemImage)
                .font(Theme.text(.caption, weight: .semibold))
                .foregroundStyle(Theme.inkFaint)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.text(.body, weight: .medium))
                    .foregroundStyle(Theme.inkMuted)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.Space.md)
    }
}

/// Hairline between rows, inset to the text column so the tick boxes form a clean edge.
struct RowRule: View {
    var inset: CGFloat = 34

    var body: some View {
        Rectangle()
            .fill(Theme.rule)
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

/// The single card a screen is allowed: today's session.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(Theme.Space.lg)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Theme.surface)
            )
    }
}

/// Gym / Home switch. Three segments rather than two: `Auto` keeps the phase in charge,
/// which is what the app did before this control existed and is still the right default.
///
/// Graphite, never the accent — the oxide means heat or deficit, and where someone is
/// training is neither.
struct LocationSwitch: View {
    @Binding var selection: TrainingLocation
    /// Only used for the caption, so "Auto" can say which way it resolved today.
    var phaseGymOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: 0) {
                ForEach(TrainingLocation.allCases) { option in
                    let isOn = option == selection
                    Button {
                        withAnimation(Theme.settle) { selection = option }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: option.systemImage)
                                .font(Theme.text(.detail, weight: .bold))
                            Text(option.label)
                                .font(Theme.text(.callout, weight: .semibold))
                                .tracking(0.3)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, Theme.Space.xs)
                        .foregroundStyle(isOn ? Theme.canvas : Theme.inkMuted)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isOn ? Theme.done : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.label) variants")
                    .accessibilityAddTraits(isOn ? [.isSelected] : [])
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surface)
            )

            Text(selection.caption(phase: phaseGymOpen))
                .font(Theme.text(.detail))
                .foregroundStyle(Theme.inkFaint)
        }
    }
}

/// "I have N minutes today" — Full / 45 / 30 / 20.
///
/// Built as a segmented switch rather than a new vocabulary item because it answers the same
/// shape of question `LocationSwitch` does: one of a short fixed set, changing how the day's
/// session is built. `Theme.done` for the selected state, never the oxide accent — the accent
/// means heat or deficit, and the minutes available are neither.
struct TimeBoxSwitch: View {
    @Binding var minutes: Int
    @Binding var day: String
    /// The day being viewed, which is what a chosen box gets stamped with.
    var date: Date

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimeBoxPreference.options, id: \.self) { option in
                let isOn = minutes == option
                Button {
                    withAnimation(Theme.settle) {
                        minutes = option
                        day = TimeBoxPreference.dayKey(date)
                    }
                } label: {
                    Text(TimeBoxPreference.label(option))
                        .font(Theme.text(.callout, weight: .semibold))
                        .tracking(0.3)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, Theme.Space.xs)
                        .foregroundStyle(isOn ? Theme.canvas : Theme.inkMuted)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isOn ? Theme.done : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option == 0 ? "Full session" : "\(option) minutes")
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surface))
    }
}

/// Primary action. One per screen, full width, unmistakable at arm's length.
struct InstrumentButton: View {
    let title: String
    var systemImage: String?
    /// Graphite by default — the accent belongs to heat and deficit, not to every button.
    var tint: Color = Theme.done
    var filled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.sm) {
                if let systemImage {
                    Image(systemName: systemImage).font(Theme.text(.callout, weight: .bold))
                }
                Text(title)
                    .font(Theme.text(.body, weight: .semibold))
                    .tracking(0.3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(filled ? Theme.canvas : tint)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(filled ? tint : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(filled ? Color.clear : tint.opacity(0.5), lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

/// Screen scaffold: canvas colour, a left-aligned title block, and scrolling content.
struct Screen<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(Theme.text(.display, weight: .bold))
                            .foregroundStyle(Theme.ink)
                        if let subtitle {
                            Text(subtitle)
                                .font(Theme.text(.callout))
                                .foregroundStyle(Theme.inkFaint)
                        }
                    }
                    .padding(.top, Theme.Space.sm)

                    content
                }
                .padding(.horizontal, Theme.Space.xl)
                .padding(.bottom, Theme.Space.xxl)
            }
        }
    }
}

/// A "Done" button on the keyboard's own toolbar, so a text field always has a way to
/// dismiss it — a multi-line field swallows the return key as a newline, and a number pad
/// has no return key at all.
extension View {
    func dismissKeyboardToolbar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                    )
                }
            }
        }
    }
}
