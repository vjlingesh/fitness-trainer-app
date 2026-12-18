import XCTest
@testable import FitnessTrainer

/// Serving the current rung under the id the plan asks for.
///
/// The two properties worth pinning are both about what must *not* disappear: every key
/// survives `resolve`, because `MuscleHeat` looks a logged set's id up in it and a missing key
/// is indistinguishable from "trained nothing"; and the non-anchor rungs must vanish from
/// `swappable`, because otherwise the swap pool offers three versions of the same movement.
///
/// Mirrors the ladder-substitution cases in the Android app.
final class LadderResolutionTests: XCTestCase {

    private func exercise(
        _ id: String, muscles: [String] = ["quads"],
        progressionPattern: String = "", ladder: [String] = []
    ) -> Exercise {
        var e = Exercise(
            id: id, name: id, muscles: muscles, pattern: "squat",
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
        e.progressionPattern = progressionPattern
        e.ladder = ladder
        return e
    }

    private var catalog: [String: Exercise] {
        let all = [
            exercise("split_squat_supported"),
            exercise(
                "split_squat",
                progressionPattern: "single_leg_squat",
                ladder: ["split_squat_supported", "split_squat", "split_squat_rfe"]
            ),
            exercise("split_squat_rfe"),
            exercise("farmer_carry", muscles: ["grip"]),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    private func state(_ rung: Int) -> ExerciseProgressState {
        ExerciseProgressState(exerciseID: "split_squat", rung: rung, since: .distantPast)
    }

    func testWithNoStateTheAnchorServesItself() {
        // The catalog default is the anchor's own index, so nothing changes on day one.
        let out = LadderResolution.resolve(exercises: catalog, states: [])
        XCTAssertEqual(out["split_squat"]?.id, "split_squat")
    }

    func testTheAnchorsKeyServesTheCurrentRung() {
        let out = LadderResolution.resolve(exercises: catalog, states: [state(0)])
        XCTAssertEqual(out["split_squat"]?.id, "split_squat_supported")
        XCTAssertEqual(out["split_squat"]?.name, "split_squat_supported")
    }

    func testEveryKeySurvivesResolution() {
        // MuscleHeat looks a logged set's exerciseID up in this map. A dropped key contributes
        // no muscles, which is how real work vanishes from the body figure.
        let out = LadderResolution.resolve(exercises: catalog, states: [state(0)])
        XCTAssertEqual(Set(out.keys), Set(catalog.keys))
        XCTAssertEqual(out["split_squat_rfe"]?.id, "split_squat_rfe")
    }

    func testACatalogWithNoLaddersIsReturnedUntouched() {
        let plain = ["farmer_carry": exercise("farmer_carry")]
        XCTAssertEqual(
            Set(LadderResolution.resolve(exercises: plain, states: []).keys),
            Set(plain.keys)
        )
    }

    func testSwappableDropsTheNonAnchorRungs() {
        // Otherwise one rebuilt session can offer the supported split squat AND the loaded
        // one, three entries all working quads.
        let out = LadderResolution.swappable(exercises: catalog, states: [state(0)])
        XCTAssertEqual(Set(out.keys), ["split_squat", "farmer_carry"])
        XCTAssertEqual(out["split_squat"]?.id, "split_squat_supported",
                       "the anchor's key still carries whichever rung is current")
    }

    func testAnchorsByRungMapsEveryRungIncludingTheAnchorItself() {
        let anchors = LadderResolution.anchorsByRung(catalog)
        XCTAssertEqual(anchors["split_squat_supported"], "split_squat")
        XCTAssertEqual(anchors["split_squat"], "split_squat")
        XCTAssertEqual(anchors["split_squat_rfe"], "split_squat")
        XCTAssertNil(anchors["farmer_carry"], "an exercise in no ladder is absent, not self-mapped")
    }

    func testARungIndexPastTheLadderLeavesTheAnchorAlone() {
        // Belt and braces: the loader rejects a malformed ladder, but a stale stored rung
        // must degrade to "serve the anchor" rather than serve nothing.
        let out = LadderResolution.resolve(exercises: catalog, states: [state(9)])
        XCTAssertEqual(out["split_squat"]?.id, "split_squat")
    }
}
