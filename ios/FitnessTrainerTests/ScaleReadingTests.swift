import SwiftData
import XCTest
@testable import FitnessTrainer

@MainActor
final class ScaleReadingTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() { container = nil }

    func testScaleReadingPersistsWithOnlyRequiredFields() throws {
        let row = ScaleReading(date: .now, weightLb: 160.0, bodyFatPct: 18.0, source: "manual")
        context.insert(row)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<ScaleReading>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].weightLb, 160.0)
        XCTAssertNil(rows[0].visceralFat)
    }

    func testScaleReadingCarriesOptionalFields() throws {
        let row = ScaleReading(
            date: .now, weightLb: 160.0, bodyFatPct: 18.0, source: "manual",
            fatFreeWeightLb: 131.2, visceralFat: 6, bmrKcal: 1700
        )
        context.insert(row)
        try context.save()
        let rows = try context.fetch(FetchDescriptor<ScaleReading>())
        XCTAssertEqual(rows[0].visceralFat, 6)
        XCTAssertEqual(rows[0].bmrKcal, 1700)
    }
}
