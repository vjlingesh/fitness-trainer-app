import SwiftUI

/// The design tokens. Clinical-instrument direction: warm graphite surfaces, one oxide-red
/// accent reserved for heat and deficit, numerals in tabular monospace.
///
/// Every colour is built from the same hue so light and dark stay related, and neutrals are
/// tinted toward the accent rather than being flat grey.
enum Theme {

    /// Oxide red. The only chromatic colour in the app, and it means exactly two things:
    /// **heat** (a muscle group trained hard and recently) and **deficit** (work owed, a
    /// missed day, something not bought). Nothing else — not chrome, not selection, not
    /// primary actions, not errors, not urgency. Every one of those reaching for it is what
    /// turns a signal colour into decoration, at which point the heatmap stops carrying
    /// information. Use `done` (graphite) for actions and affirmation, `ink` for emphasis.
    static let accentHue: Double = 0.035          // ~13°, warm red
    static let accent = Color(hue: accentHue, saturation: 0.72, brightness: 0.78)

    /// The accent **set as small text**, and nothing more. Same hue, same meaning, same rule:
    /// heat and deficit only. It exists because `accent` measures 4.02:1 on the light canvas,
    /// which is fine for the 28pt figure on Week but fails AA at the 12–13pt sites that also
    /// legitimately mean deficit. `accent` cannot simply be darkened to fix them — it is the
    /// heat ramp's endpoint, and `Theme.heat(0)`'s continuity with `Theme.inert` is calibrated
    /// against it, so moving it would retune the body map to satisfy a caption.
    ///
    /// **This is a second name for the same signal, not a second signal.** `DesignSystemTests`
    /// counts it under the same allow-list budget as `accent` for exactly that reason — a
    /// token outside the audit is a hole in the audit.
    static let accentText = adaptive(
        light: Color(hue: accentHue, saturation: 0.78, brightness: 0.50),
        dark: Color(hue: accentHue, saturation: 0.55, brightness: 0.90)
    )

    // MARK: - Surfaces

    /// Page background. Warm near-black in dark, warm near-white in light.
    static let canvas = adaptive(
        light: Color(hue: accentHue, saturation: 0.020, brightness: 0.975),
        dark: Color(hue: accentHue, saturation: 0.070, brightness: 0.085)
    )

    /// Raised surface for the one card a screen is allowed.
    static let surface = adaptive(
        light: .white,
        dark: Color(hue: accentHue, saturation: 0.060, brightness: 0.145)
    )

    /// Hairline rules and tick marks.
    static let rule = adaptive(
        light: Color(hue: accentHue, saturation: 0.05, brightness: 0.86),
        dark: Color(hue: accentHue, saturation: 0.10, brightness: 0.28)
    )

    /// The empty half of a meter or a cold muscle.
    static let inert = adaptive(
        light: Color(hue: accentHue, saturation: 0.035, brightness: 0.91),
        dark: Color(hue: accentHue, saturation: 0.085, brightness: 0.22)
    )

    // MARK: - Ink

    static let ink = adaptive(
        light: Color(hue: accentHue, saturation: 0.16, brightness: 0.12),
        dark: Color(hue: accentHue, saturation: 0.04, brightness: 0.97)
    )

    /// The two quiet ink levels are re-spaced together, and that is why neither can be nudged
    /// on its own. `inkFaint` measured 2.38:1 on the light canvas — it is the app's default
    /// secondary text colour, not a corner token, so the brief's "legible at arm's length"
    /// was failing on most of the supporting text in the app. The smallest change that clears
    /// 4.5:1 in light lands `inkFaint` exactly on `inkMuted`'s old brightness, so `inkMuted`
    /// moves too or the two roles collapse into one. Hue and saturation are untouched: the
    /// warm-graphite tinting is the direction, only the lightness was wrong.
    /// `ContrastTests` measures all four values against `canvas` *and* `surface`.
    static let inkMuted = adaptive(
        light: Color(hue: accentHue, saturation: 0.09, brightness: 0.36),
        dark: Color(hue: accentHue, saturation: 0.06, brightness: 0.76)
    )

    static let inkFaint = adaptive(
        light: Color(hue: accentHue, saturation: 0.07, brightness: 0.46),
        dark: Color(hue: accentHue, saturation: 0.07, brightness: 0.58)
    )

    /// Completion. Deliberately graphite rather than green: the accent is reserved for
    /// heat and deficit, and a second signal colour would dilute it.
    static let done = adaptive(
        light: Color(hue: accentHue, saturation: 0.10, brightness: 0.26),
        dark: Color(hue: accentHue, saturation: 0.05, brightness: 0.88)
    )

    // MARK: - Heat ramp

    /// Recovered (cold) through still-recovering (hot). One hue: only chroma and lightness
    /// move, so the ramp reads as a single quantity rather than a rainbow.
    ///
    /// Saturation rises with `t` squared, and that exponent is the whole point. A linear
    /// ramp starting at 0.16 painted a group at 0.14 heat — all but recovered — in a dim
    /// oxide brick, and against this warm near-black canvas a nearly-cold muscle read as
    /// orange. The map looked like nothing ever cooled while the numbers underneath were
    /// correct. Squared, the bottom third of the ramp is effectively neutral and the accent
    /// only appears when a group genuinely still owes recovery, which is what the accent is
    /// reserved to mean. Keep the cold end at or near zero saturation if these are retuned.
    static func heat(_ value: Double) -> Color {
        let t = min(max(value, 0), 1)
        guard t > 0.001 else { return inert }
        let chroma = t * t
        return adaptive(
            light: Color(
                hue: accentHue,
                saturation: 0.03 + 0.75 * chroma,
                brightness: 0.91 - 0.23 * t
            ),
            dark: Color(
                hue: accentHue,
                saturation: 0.085 + 0.70 * chroma,
                brightness: 0.22 + 0.56 * t
            )
        )
    }

    // MARK: - Body-comp chart progress

    /// **The charts are drawn in ink, and the only colour on them is progress against goal.**
    ///
    /// They used to glow: a cool cyan line under two blurred passes, over an area fill, with
    /// drifting motes. It was the one screen in the app with a colour of its own, and it read as
    /// borrowed from somewhere else — which it was. The line is `ink` now, the same white every
    /// other figure on the screen is set in, and the two tokens below are the only chroma left.
    ///
    /// They are a fill under the line, never the line itself, and they mean exactly one thing:
    /// **did this day move toward the goal or away from it**. Green ahead, red behind, at a low
    /// enough opacity to read as a wash rather than as a second trace.
    ///
    /// Why this does not break the accent rule: the oxide accent means heat or deficit and sits
    /// at ~13°. `chartBehind` is a cool crimson at ~355° — adjacent on the wheel, so it is worth
    /// being explicit that these can only ever appear as a gradient under a body-comp trend
    /// line, on one screen, and that `DesignSystemTests` pins that confinement by file. A body
    /// map and a chart fill are never in view together.
    static let chartAhead = adaptive(
        light: Color(hue: 0.38, saturation: 0.62, brightness: 0.52),
        dark: Color(hue: 0.38, saturation: 0.55, brightness: 0.82)
    )

    /// The other half of the pair. Same one meaning, same confinement, same audit.
    static let chartBehind = adaptive(
        light: Color(hue: 0.985, saturation: 0.62, brightness: 0.58),
        dark: Color(hue: 0.985, saturation: 0.58, brightness: 0.86)
    )

    // MARK: - Type

    /// The type scale. Nine steps, because a screen that needs a tenth is a screen doing
    /// too much — and because sizes scattered through the views drift into each other
    /// (13pt and 14pt competing for the same job) until nothing means anything.
    ///
    /// Text set through here scales with the system text size; a raw `.system(size:)`
    /// doesn't, which is why views shouldn't reach for one.
    enum TextRole: CGFloat {
        case display = 30    // screen title
        case verdict = 26    // a one-word readout sized to sit beside a 28pt figure
        case title = 22      // the headline inside a panel
        case heading = 18    // exercise name
        case rowTitle = 16   // the first line of a tickable row
        case body = 15       // sentences
        case callout = 14    // secondary sentences, buttons
        case detail = 13     // the quiet line under a title
        case caption = 12    // notes, hints
        case micro = 11      // labels, units
        case tick = 10       // the smallest thing that still has to be legible
    }

    static func text(_ role: TextRole, weight: Font.Weight = .regular) -> Font {
        .system(size: scaled(role.rawValue), weight: weight)
    }

    /// Data: tabular monospace so columns of weights line up.
    static func figure(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: scaled(size), weight: weight, design: .monospaced)
    }

    /// Point size adjusted for the reader's chosen text size.
    private static func scaled(_ size: CGFloat) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
    }

    /// Small all-caps label. Used sparingly, never for anything longer than three words.
    struct Label: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(Theme.text(.micro, weight: .semibold))
                .tracking(0.9)
                .textCase(.uppercase)
                .foregroundStyle(Theme.inkFaint)
        }
    }

    // MARK: - Space

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    static let corner: CGFloat = 14

    // MARK: - Motion

    static let settle = Animation.spring(response: 0.32, dampingFraction: 0.86)

    /// The body map's outline drawing itself on entry — an instrument tracing its scale
    /// before it reports a reading.
    static let draw = Animation.easeOut(duration: 0.65)

    /// A muscle filling to its heat on entry. Slower and looser than `settle`, because it
    /// runs staggered down the figure and wants to read as a sweep rather than a snap.
    static let sweep = Animation.spring(response: 0.55, dampingFraction: 0.82)

    /// The breath under a group that still owes recovery. Long enough to be felt rather
    /// than watched; nothing recovered ever uses it.
    static let breath = Animation.easeInOut(duration: 2.6)

    // MARK: - Helper

    private static func adaptive(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension View {
    func labelStyleSmallCaps() -> some View { modifier(Theme.Label()) }
}
