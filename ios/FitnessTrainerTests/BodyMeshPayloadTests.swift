import XCTest

@testable import FitnessTrainer

/// What the 3D body map hands across the bridge.
///
/// The page paints and never computes — `Theme.heat` is tuned by eye and pinned by
/// `DesignSystemTests`, and reimplementing the ramp in JavaScript would be a third copy that no
/// test pins. These are the assertions that keep the colour on this side of the bridge.
final class BodyMeshPayloadTests: XCTestCase {
    private let groups = [
        MuscleGroup(id: "chest", name: "Chest", side: "front", members: ["chest"], recoveryHours: 48),
        MuscleGroup(
            id: "deep_core", name: "Deep Core", side: "front", members: ["deep_core"],
            recoveryHours: 24, parent: "abs"
        ),
    ]

    func testEveryGroupGetsAColour() {
        let colours = BodyMeshPayload.colours(heat: ["chest": 1.0], groups: groups)
        XCTAssertEqual(Set(colours.keys), ["chest", "deep_core"])
    }

    /// A group with no heat is cold, not absent. An absent key leaves the mesh at its default
    /// grey, which is the same reading — but only by accident, and only until the default moves.
    func testAGroupWithNoHeatIsStillPainted() {
        let colours = BodyMeshPayload.colours(heat: [:], groups: groups)
        XCTAssertEqual(colours.count, 2)
    }

    func testColoursAreHexTriplets() {
        let colours = BodyMeshPayload.colours(heat: ["chest": 0.5], groups: groups)
        for (id, hex) in colours {
            XCTAssertEqual(hex.count, 7, "\(id) -> \(hex)")
            XCTAssertTrue(hex.hasPrefix("#"), "\(id) -> \(hex)")
            XCTAssertNotNil(Int(hex.dropFirst(), radix: 16), "\(id) -> \(hex) is not hex")
        }
    }

    /// The FT-024 bug in miniature: a ramp that paints hot and cold the same colour costs the map
    /// its whole job. The page cannot reintroduce it, so this is where it is caught.
    func testHotAndColdDiffer() {
        let colours = BodyMeshPayload.colours(heat: ["chest": 1.0, "deep_core": 0.0], groups: groups)
        XCTAssertNotEqual(colours["chest"], colours["deep_core"])
    }

    /// Heat arrives as raw debt and the map wants `shown()`, the same compression the plate used.
    /// Two hits and three hits must not paint the same colour.
    func testTheRampIsNotClamped() {
        let two = BodyMeshPayload.colours(heat: ["chest": 2.0], groups: groups)["chest"]
        let three = BodyMeshPayload.colours(heat: ["chest": 3.0], groups: groups)["chest"]
        XCTAssertNotEqual(two, three)
    }

    func testJSONIsDeterministic() {
        let colours = ["chest": "#ff0000", "deep_core": "#00ff00"]
        XCTAssertEqual(BodyMeshPayload.json(colours), BodyMeshPayload.json(colours))
    }

    func testJSONIsSortedSoARepaintIsRecognisable() {
        let json = BodyMeshPayload.json(["deep_core": "#00ff00", "chest": "#ff0000"])
        // Delimited with ## because the payload itself contains `"#`, which would close a
        // single-hash raw string early.
        XCTAssertEqual(json, ##"{"chest":"#ff0000","deep_core":"#00ff00"}"##)
    }

    func testDeepGroupsAreListedForTheLayerToggle() {
        XCTAssertEqual(BodyMeshPayload.deepGroupIds(groups: groups), ["deep_core"])
    }

    /// Decision D1's list is the spec's, not an opinion of this type's. A surface group must not
    /// be hidden behind the toggle.
    func testSurfaceGroupsAreNotDeep() {
        XCTAssertFalse(BodyMeshPayload.deepGroupIds(groups: groups).contains("chest"))
    }
}
