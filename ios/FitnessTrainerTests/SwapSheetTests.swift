import SwiftData
import XCTest
@testable import FitnessTrainer

/// `SwapSheet.offered` and `record(_:)` aren't directly callable from a test (private on a
/// SwiftUI View), so these mirror the logic the same way
/// `LoadModelTests.testASwappedAwayPlannedSlotIsNotCountedAsMissed` mirrors `record(_:)` —
/// by re-running the same filter/guard against the real model types and asserting on the
/// result.
final class SwapSheetTests: XCTestCase {

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// `LogStore.session` keys a row by (date, title) alone, and a ref'd slot's title is
    /// its class's own name — so offering that same class in its own picker would let a
    /// user "swap" a class for itself.
    func testAPlannedSlotsOwnClassIsNotOffered() {
        let yinHips = Slot(
            kind: "class", title: "WeWell Active Yin - Hips", timeOfDay: "evening", time: "18:00",
            detail: "", optional: false, muscles: ["hip_flexors"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: false, ref: "yin_hips"
        )
        let sameClass = StudioClass(
            id: "yin_hips", name: "WeWell Active Yin - Hips", room: "Studio",
            kind: "class", muscles: ["hip_flexors"], note: ""
        )

        let plannedTitles: Set<String> = [yinHips.title]
        let offered = [sameClass].filter { $0.name != yinHips.title && !plannedTitles.contains($0.name) }

        XCTAssertTrue(offered.isEmpty, "a slot's own class must not appear in its own swap picker")
    }

    /// Phase 0 Thursday plans both Abs & Arms and Flow Yoga. Swapping Abs & Arms must not
    /// offer Flow Yoga, because Flow Yoga's own planned row shares its title with the class.
    func testAnotherPlannedSlotsClassIsNotOffered() {
        let absArms = Slot(
            kind: "class", title: "WeWell We Build - Abs & Arms", timeOfDay: "AM", time: "07:00",
            detail: "", optional: false, muscles: ["core"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: "build_abs_arms"
        )
        let flowYoga = Slot(
            kind: "class", title: "WeWell Flow Yoga", timeOfDay: "evening", time: "18:00",
            detail: "", optional: false, muscles: ["hip_flexors"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: "flow_yoga"
        )
        let flowYogaClass = StudioClass(
            id: "flow_yoga", name: "WeWell Flow Yoga", room: "Studio",
            kind: "class", muscles: ["hip_flexors"], note: ""
        )

        let plannedTitles: Set<String> = [absArms.title, flowYoga.title]
        let offered = [flowYogaClass].filter { $0.name != absArms.title && !plannedTitles.contains($0.name) }

        XCTAssertTrue(offered.isEmpty, "a class already planned elsewhere today must not be offered")
    }

    /// After Aug 6 the phase's `rooms` is Zen Room only. `offered` mirrors `SwapSheet`'s own
    /// filter, which must exclude a Training Studio class on top of the existing
    /// planned-title filters -- otherwise the picker offers a booking that can't be made.
    func testInaccessibleRoomsAreNotOffered() {
        let zenClass = StudioClass(
            id: "yin_hips", name: "Zen Room - We Move | Active Yin for Hips", room: "Zen Room",
            kind: "mobility", muscles: ["hip_flexors"], note: ""
        )
        let trainingStudioClass = StudioClass(
            id: "build_abs_arms", name: "Training Studio - We Build | Abs & Arms",
            room: "Training Studio", kind: "class", muscles: ["core"], note: ""
        )

        let rooms = ["Zen Room"]
        let replacingTitle: String? = nil
        let plannedTitles: Set<String> = []
        let offered = [zenClass, trainingStudioClass].filter {
            rooms.contains($0.room) && $0.name != replacingTitle && !plannedTitles.contains($0.name)
        }

        XCTAssertEqual(offered.map(\.id), ["yin_hips"], "a room the phase can't book must never be offered")
    }

    /// Even if a self-swap were somehow invoked, `record(_:)`'s guard must refuse it rather
    /// than fetch-and-clobber the same row the swap sheet would otherwise stand down.
    @MainActor
    func testRecordingASelfSwapWritesNothing() throws {
        let context = ModelContext(try container())
        let yinHips = Slot(
            kind: "class", title: "WeWell Active Yin - Hips", timeOfDay: "evening", time: "18:00",
            detail: "", optional: false, muscles: ["hip_flexors"], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: false, ref: "yin_hips"
        )
        let sameClass = StudioClass(
            id: "yin_hips", name: "WeWell Active Yin - Hips", room: "Studio",
            kind: "class", muscles: ["hip_flexors"], note: ""
        )

        let existing = try XCTUnwrap(LogStore.session(
            for: .now, title: yinHips.title, kind: yinHips.kind, muscles: yinHips.muscles, in: context
        ))
        existing.done = true

        // Mirrors SwapSheet.record(_:)'s guard.
        func record(_ entry: StudioClass, replacing: Slot?) {
            guard entry.name != replacing?.title else { return }
            XCTFail("a self-swap must return before touching the log")
        }
        record(sameClass, replacing: yinHips)

        XCTAssertTrue(existing.done, "the guard must leave attendance alone")
        XCTAssertFalse(existing.wasSwapped, "the guard must not mark a self-swap")
        XCTAssertEqual(existing.reason, "")
    }
}
