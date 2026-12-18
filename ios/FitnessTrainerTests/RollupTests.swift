import XCTest
@testable import FitnessTrainer

/// The readiness list is two levels: the plate draws every structure, the list shows one row
/// per region. Splitting the cuff into four is the point — they are trained and missed
/// separately — but four cuff rows in a five-row list would crowd out every other region.
final class RollupTests: XCTestCase {

    private func group(_ id: String, parent: String = "", hours: Double = 24) -> MuscleGroup {
        MuscleGroup(
            id: id, name: id.capitalized, side: "back",
            members: [id], recoveryHours: hours, parent: parent
        )
    }

    private let groups = [
        MuscleGroup(id: "quads", name: "Quads", side: "front", members: ["quads"], recoveryHours: 48),
        MuscleGroup(id: "rotator_cuff", name: "Rotator Cuff", side: "back",
                    members: ["rotator_cuff"], recoveryHours: 24),
        MuscleGroup(id: "supraspinatus", name: "Supraspinatus", side: "back",
                    members: ["supraspinatus"], recoveryHours: 24, parent: "rotator_cuff"),
        MuscleGroup(id: "subscapularis", name: "Subscapularis", side: "back",
                    members: ["subscapularis"], recoveryHours: 24, parent: "rotator_cuff"),
    ]

    func testChildrenDoNotAppearAsTheirOwnRows() {
        let rows = BodyView.readiness(groups: groups, heat: [:], lastTrained: [:])
        let ids = rows.map(\.group.id)
        XCTAssertEqual(Set(ids), ["quads", "rotator_cuff"])
        XCTAssertFalse(ids.contains("supraspinatus"), "a child must not get its own row")
    }

    func testAParentTakesTheWarmestOfItsChildren() {
        // Not an average. A list of what is ready to train must not call a region cold
        // because three of its four muscles are — the one that was just loaded is the one
        // that decides whether the shoulder can take more work.
        let rows = BodyView.readiness(
            groups: groups,
            heat: ["supraspinatus": 0.9, "subscapularis": 0.1, "rotator_cuff": 0.0],
            lastTrained: [:]
        )
        let cuff = rows.first { $0.group.id == "rotator_cuff" }
        XCTAssertEqual(cuff?.heat ?? 0, 0.9, accuracy: 0.001)
    }

    func testAParentTakesTheMostRecentTrainingAmongItsChildren() {
        // The other direction, and also not an average: a region must not read as neglected
        // because one head was missed while the rest were trained yesterday.
        let rows = BodyView.readiness(
            groups: groups, heat: [:],
            lastTrained: ["supraspinatus": 1, "subscapularis": 9]
        )
        XCTAssertEqual(rows.first { $0.group.id == "rotator_cuff" }?.days, 1)
    }

    func testANeverTrainedChildDoesNotMakeTheParentLookTrained() {
        // `lastTrained` omits a group never trained rather than reporting zero, and zero
        // means "trained today". A missing child must contribute nothing at all.
        let rows = BodyView.readiness(
            groups: groups, heat: [:], lastTrained: ["supraspinatus": 3]
        )
        XCTAssertEqual(rows.first { $0.group.id == "rotator_cuff" }?.days, 3)
    }

    func testAParentWithNothingTrainedReportsNoDays() {
        let rows = BodyView.readiness(groups: groups, heat: [:], lastTrained: [:])
        XCTAssertNil(rows.first { $0.group.id == "rotator_cuff" }?.days ?? nil)
    }

    func testTheRealCatalogRollsUpToFarFewerRowsThanItDraws() {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        // swiftlint:disable:next force_try - in a test a throw here should fail loudly, not be handled
        let plan = try! JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        let rows = BodyView.readiness(groups: plan.body.groups, heat: [:], lastTrained: [:])
        XCTAssertLessThan(
            rows.count, plan.body.groups.count,
            "nothing is rolling up — the split just made the list longer"
        )
        XCTAssertTrue(rows.allSatisfy { $0.group.parent.isEmpty })
    }
}
