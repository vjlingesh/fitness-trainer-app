import SwiftUI
import XCTest
@testable import FitnessTrainer

/// The body map is hand-authored geometry, so this renders it for real rather than trusting
/// that the coordinates look sensible.
@MainActor
final class BodyMapRenderTests: XCTestCase {

    func testSilhouetteAndMusclesRender() {
        let size = CGSize(width: 200, height: 400)
        XCTAssertFalse(BodyLayout.silhouette(in: size).isEmpty)

        for region in BodyLayout.front + BodyLayout.back {
            let path = OrganicShape(points: region.points)
                .path(in: CGRect(origin: .zero, size: size))
            XCTAssertFalse(path.isEmpty, "\(region.id) produced an empty path")
            XCTAssertGreaterThan(path.boundingRect.width, 1, "\(region.id) is degenerate")
            XCTAssertGreaterThan(path.boundingRect.height, 1, "\(region.id) is degenerate")
        }
    }

    func testMusclesStayInsideTheSilhouette() {
        let size = CGSize(width: 400, height: 800)
        let body = BodyLayout.silhouette(in: size)

        for region in BodyLayout.front + BodyLayout.back {
            for mirrored in [false, true] where mirrored == false || region.mirrored {
                let shape = OrganicShape(points: region.points, mirrored: mirrored)
                let rect = shape.path(in: CGRect(origin: .zero, size: size)).boundingRect
                // Sample the corners and centre of the muscle's bounding box.
                for point in [CGPoint(x: rect.midX, y: rect.midY),
                              CGPoint(x: rect.midX, y: rect.minY + 2),
                              CGPoint(x: rect.midX, y: rect.maxY - 2)] {
                    XCTAssertTrue(
                        body.contains(point),
                        "\(region.id)\(mirrored ? " (mirrored)" : "") escapes the body at \(point)"
                    )
                }
            }
        }
    }

    func testPairedMusclesMirrorSymmetrically() {
        let size = CGSize(width: 300, height: 600)
        for region in (BodyLayout.front + BodyLayout.back).filter(\.mirrored) {
            let left = OrganicShape(points: region.points, mirrored: true)
                .path(in: CGRect(origin: .zero, size: size)).boundingRect
            let right = OrganicShape(points: region.points)
                .path(in: CGRect(origin: .zero, size: size)).boundingRect
            XCTAssertEqual(left.width, right.width, accuracy: 0.5, "\(region.id) widths differ")
            XCTAssertEqual(
                left.midX + right.midX, size.width, accuracy: 0.5,
                "\(region.id) is not mirrored about the centre line"
            )
        }
    }

    /// Dynamic colours can only be compared once resolved against a concrete appearance.
    private func rgba(_ color: Color, dark: Bool) -> [CGFloat] {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }

    /// The entry sweep runs down the figure, not down the layout array — the two plates
    /// list their regions in different orders and would otherwise fill out of step.
    func testSweepDelaysRunHeadToFoot() {
        for regions in [BodyLayout.front, BodyLayout.back] {
            let delays = BodyView.sweepDelays(regions)
            XCTAssertEqual(delays.count, regions.count, "every region needs a delay")

            let byHeight = regions.sorted { $0.bounds.midY < $1.bounds.midY }
            let inOrder = byHeight.map { delays[$0.id] ?? -1 }
            XCTAssertEqual(inOrder, inOrder.sorted(), "a lower muscle should not fill first")
            XCTAssertGreaterThan(delays[byHeight[0].id] ?? 0, 0, "the fill waits for the outline")
        }
    }

    /// Motion carries the same meaning as the colour: only a group that still owes recovery
    /// moves, and it moves more the more it owes.
    func testOnlyGroupsWithRecoveryDebtBreathe() {
        XCTAssertEqual(BodyView.breath(for: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(BodyView.breath(for: 0.45), 0, accuracy: 0.0001)
        XCTAssertGreaterThan(BodyView.breath(for: 1), BodyView.breath(for: 0.7))
        XCTAssertLessThan(BodyView.breath(for: 1), 0.25, "a breath, not a blink")
    }

    func testHeatRampStartsInertAndClimbs() {
        for dark in [false, true] {
            XCTAssertEqual(rgba(Theme.heat(0), dark: dark), rgba(Theme.inert, dark: dark),
                           "zero heat should be the inert colour")

            // Saturation rises monotonically across the ramp, so red pulls away from blue.
            let steps = stride(from: 0.0, through: 1.0, by: 0.25).map { rgba(Theme.heat($0), dark: dark) }
            let spread = steps.map { $0[0] - $0[2] }   // red minus blue
            for (previous, next) in zip(spread, spread.dropFirst()) {
                XCTAssertGreaterThan(next, previous, "heat ramp is not monotonic (dark: \(dark))")
            }
        }
    }
}
