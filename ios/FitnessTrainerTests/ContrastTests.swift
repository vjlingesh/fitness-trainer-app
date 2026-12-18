import SwiftUI
import XCTest
@testable import FitnessTrainer

/// Contrast, computed rather than eyeballed.
///
/// The ink ramp was tuned by eye against dark mode and light mode inherited the derivation,
/// which left `inkFaint` — the app's default secondary text colour, 93 call sites — at 2.38:1
/// on the light canvas against a 4.5:1 floor. Nothing caught it because nothing measured it,
/// and it contradicts the brief's own "legible at arm's length" principle.
///
/// Every text token is checked against **both** surfaces it is actually drawn on, in **both**
/// themes. Checking only `canvas` is what makes a token look fixed while it still fails on a
/// card: the first pass at this landed `inkFaint` dark at a value that cleared the canvas and
/// missed `surface` by 0.1.
final class ContrastTests: XCTestCase {

    /// WCAG 2.1 SC 1.4.3: 4.5:1 for text below 18.66pt bold / 24pt regular. Every token here
    /// is used at those sizes somewhere, so all of them are held to the small-text floor.
    private let floor: Double = 4.5

    private func components(_ color: Color, _ style: UIUserInterfaceStyle) -> (Double, Double, Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    /// WCAG relative luminance of an sRGB colour.
    private func luminance(_ color: Color, _ style: UIUserInterfaceStyle) -> Double {
        let (r, g, b) = components(color, style)
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func ratio(_ foreground: Color, on background: Color, _ style: UIUserInterfaceStyle) -> Double {
        let a = luminance(foreground, style), b = luminance(background, style)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testEveryTextTokenClearsAAOnBothSurfacesInBothThemes() {
        let tokens: [(String, Color)] = [
            ("ink", Theme.ink),
            ("inkMuted", Theme.inkMuted),
            ("inkFaint", Theme.inkFaint),
            ("done", Theme.done),
            ("accentText", Theme.accentText),
        ]
        let grounds: [(String, Color)] = [("canvas", Theme.canvas), ("surface", Theme.surface)]
        let styles: [(String, UIUserInterfaceStyle)] = [("light", .light), ("dark", .dark)]

        for (tokenName, token) in tokens {
            for (groundName, ground) in grounds {
                for (styleName, style) in styles {
                    let measured = ratio(token, on: ground, style)
                    XCTAssertGreaterThanOrEqual(
                        measured, floor,
                        "\(tokenName) on \(groundName) in \(styleName): "
                            + String(format: "%.2f:1", measured) + " — needs 4.5:1"
                    )
                }
            }
        }
    }

    /// `Theme.accent` itself is deliberately *not* in the list above. It is the heat ramp's
    /// endpoint and `Theme.heat(0)`'s continuity with `Theme.inert` is calibrated against it,
    /// so it cannot move to satisfy a text rule — `accentText` exists for that instead. What
    /// it must still clear is the 3:1 large-text floor, since it is set at 28pt on Week.
    func testTheAccentClearsTheLargeTextFloorItIsActuallyUsedAt() {
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            let measured = ratio(Theme.accent, on: Theme.canvas, style)
            XCTAssertGreaterThanOrEqual(
                measured, 3.0,
                "accent on canvas in \(name): " + String(format: "%.2f:1", measured)
            )
        }
    }

    /// The three ink levels have to stay distinguishable from each other, or clearing the
    /// contrast floor just collapses them into one colour with three names. The first fix
    /// proposed for `inkFaint` landed it exactly on `inkMuted`'s old value.
    func testTheThreeInkLevelsStayVisiblyApart() {
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            let ink = luminance(Theme.ink, style)
            let muted = luminance(Theme.inkMuted, style)
            let faint = luminance(Theme.inkFaint, style)
            let ordered = style == .light ? (ink < muted && muted < faint) : (ink > muted && muted > faint)
            XCTAssertTrue(ordered, "\(name): ink/inkMuted/inkFaint are out of order")
            XCTAssertGreaterThanOrEqual(
                ratio(Theme.inkMuted, on: Theme.inkFaint, style), 1.25,
                "\(name): inkMuted and inkFaint are too close to read as two levels"
            )
        }
    }
}
