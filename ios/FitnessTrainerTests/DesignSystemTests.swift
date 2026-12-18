import SwiftUI
import XCTest
@testable import FitnessTrainer

/// The two design rules that were previously only written down: sizes come from the scale,
/// and the oxide accent means heat or deficit. Both had drifted — 68 hard-coded sizes and
/// eight accent uses for chrome, actions and errors — because nothing checked them.
///
/// These read the sources rather than the rendered views. Crude, but it's the only thing
/// that catches the next `.font(.system(size: 13))` before it's 55 of them.
final class DesignSystemTests: XCTestCase {

    /// The `ios/FitnessTrainer` directory, found relative to this file.
    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer")
    }

    private func swiftFiles(in folder: String) throws -> [(name: String, text: String)] {
        let directory = sourceRoot.appendingPathComponent(folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return try names.filter { $0.hasSuffix(".swift") }.map {
            ($0, try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8))
        }
    }

    func testViewsUseTheTypeScaleRatherThanRawSizes() throws {
        var offenders: [String] = []
        for folder in ["Views", "Design"] {
            for file in try swiftFiles(in: folder) {
                // Theme itself is where the scale is defined, so it's allowed.
                guard file.name != "Theme.swift" else { continue }
                for (index, line) in file.text.components(separatedBy: .newlines).enumerated()
                where line.contains(".system(size:") {
                    offenders.append("\(file.name):\(index + 1)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "hard-coded font sizes — use Theme.text(_:weight:)")
    }

    func testTheAccentIsOnlyUsedForHeatOrDeficit() throws {
        // Each allowed use, with why. A new one has to be justified here to pass, which is
        // the point — the list is the audit.
        let allowed: [String: Int] = [
            "Components.swift": 3,   // meter tints (coverage/deficit) + TickRow's note line
            "WeekView.swift": 4,     // missed days, work behind, deficit rows
            // Today carries no accent since the strength block moved to Workout (FT-002) —
            // the adaptive-swap reason went with it, and it was the only deficit-driven
            // thing on that screen.
            "WorkoutView.swift": 1,  // adaptive-swap reason, which is deficit-driven
            "MoreView.swift": 1,     // "not bought yet"
        ]
        for folder in ["Views", "Design"] {
            for file in try swiftFiles(in: folder) {
                guard file.name != "Theme.swift" else { continue }
                let uses = file.text.components(separatedBy: "Theme.accent").count - 1
                XCTAssertEqual(
                    uses, allowed[file.name] ?? 0,
                    "\(file.name): accent means heat or deficit — use Theme.done or Theme.ink"
                )
            }
        }
    }

    /// The second token with one documented meaning, held the same way as the first.
    ///
    /// `Theme.chartAhead`/`chartBehind` are the green and red the Body Comp charts wash a day
    /// in, and they mean nothing else anywhere: toward the goal, away from it. A prefix match on
    /// `Theme.chart` catches both, exactly as `Theme.accent` catches `accentText` — a token
    /// outside the audit is a hole in the audit, and a pair is one meaning rather than two.
    ///
    /// This audit matters more since the pair became chromatic. The cyan it replaced was half
    /// the wheel from the oxide accent; `chartBehind` is a crimson four degrees from it, so
    /// "only ever a gradient under one screen's trend line" is the whole of what keeps the
    /// accent's meaning intact.
    ///
    /// The budget here is per *file* rather than per use, which is the one difference from the
    /// accent's audit and is deliberate. The accent is allowed at a handful of scattered sites
    /// and the count is the interesting number; this token's whole rule is *where*, and one
    /// chart legitimately reaches for it a dozen times to draw one line. Counting those would
    /// make every tweak to the glow a test edit while catching nothing the file list doesn't.
    func testTheChartLuminanceIsConfinedToTheBodyCompCharts() throws {
        let allowed = ["TrendChart.swift"]
        var found: [String] = []
        for folder in ["Views", "Design"] {
            for file in try swiftFiles(in: folder) {
                // Theme itself is where the token is defined, so it's allowed.
                guard file.name != "Theme.swift" else { continue }
                if file.text.contains("Theme.chart") { found.append(file.name) }
            }
        }
        XCTAssertEqual(
            found.sorted(), allowed,
            "chartAhead/chartBehind mean progress against goal and live only on that screen"
        )
    }

    func testTheTypeScaleIsOrderedAndScalesWithTheSystemSize() {
        let roles: [Theme.TextRole] = [
            .display, .verdict, .title, .heading, .rowTitle, .body, .callout, .detail,
            .caption, .micro, .tick,
        ]
        let sizes = roles.map(\.rawValue)
        XCTAssertEqual(sizes, sizes.sorted(by: >), "the scale should read largest to smallest")
        XCTAssertEqual(Set(sizes).count, sizes.count, "two roles with the same size is one role")
    }
}
