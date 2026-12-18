import Foundation
import XCTest
@testable import FitnessTrainer

/// The prompt builders, which are the whole of the estimator that can be wrong on purpose.
///
/// Pure functions over plain values, so these assert on strings rather than on a model's
/// mood — what a test can hold is that the right facts were put in front of it.
final class MealEstimatorTests: XCTestCase {

    private let context = MealEstimator.Context(
        targets: Nutrients(kcal: 2050, protein: 140, carbs: 200, fat: 65, calciumMg: 1200),
        slot: "dinner",
        plannedMeal: "Dal and roti",
        eatenSoFar: Nutrients(kcal: 900, protein: 62, carbs: 90, fat: 30, calciumMg: 400)
    )

    private var prior: MealEstimate {
        MealEstimate(
            items: [.init(name: "Dal", portion: "1 bowl", kcal: 300, proteinG: 14)],
            kcal: 620, proteinG: 24, carbsG: 70, fatG: 22, calciumMg: 180,
            confidence: .medium, uncertainty: "Couldn't tell how much ghee."
        )
    }

    private func userText(_ messages: [OpenRouterClient.Message]) -> String {
        messages.filter { $0.role == .user }.map(\.text).joined(separator: "\n")
    }

    func testThePromptCarriesTheTargetsAndWhatIsAlreadyEaten() {
        let text = userText(MealEstimator.messages(note: "", images: [], context: context))

        XCTAssertTrue(text.contains("2050 kcal"))
        XCTAssertTrue(text.contains("140 g protein"))
        XCTAssertTrue(text.contains("900 kcal"), "what's already eaten changes the answer")
        XCTAssertTrue(text.contains("dinner"), "portion norms differ sharply by slot")
        XCTAssertTrue(text.contains("Dal and roti"), "the planned meal is context, not an answer")
    }

    /// The note carries what a photo can't: oil, portion, hidden sugar. If it didn't reach
    /// the model the feature would be a photo classifier.
    func testTheNoteReachesTheModel() {
        let text = userText(MealEstimator.messages(
            note: "cooked in two tablespoons of ghee", images: [], context: context
        ))
        XCTAssertTrue(text.contains("two tablespoons of ghee"))
    }

    func testWithNoPhotoTheModelIsToldToSaySo() {
        let text = userText(MealEstimator.messages(note: "dal", images: [], context: context))
        XCTAssertTrue(text.contains("no photo"))
    }

    // MARK: - The correction loop

    /// The pair — what the model said, and what it was corrected to — is the entire
    /// learning mechanism. Sending only the new detail would let it repeat a mistake that
    /// was already pointed out.
    func testAReEstimateCarriesBothTheOriginalAndTheCorrection() {
        var corrected = prior
        corrected.kcal = 780
        corrected.proteinG = 31

        let text = userText(MealEstimator.messages(
            note: "dal and roti",
            images: [],
            context: context,
            revision: .init(previous: prior, corrected: corrected, addedDetail: "Two rotis, not three.")
        ))

        XCTAssertTrue(text.contains("620 kcal"), "the model's own earlier answer")
        XCTAssertTrue(text.contains("780 kcal"), "and what it was corrected to")
        XCTAssertTrue(text.contains("Two rotis, not three."))
        XCTAssertTrue(
            text.contains("Treat their corrections as fact"),
            "a correction the model is free to overwrite isn't a correction"
        )
    }

    /// Nothing was hand-edited, so there is no correction to send — only the new detail.
    func testAReEstimateWithoutACorrectionDoesNotInventOne() {
        let text = userText(MealEstimator.messages(
            note: "dal",
            images: [],
            context: context,
            revision: .init(previous: prior, corrected: nil, addedDetail: "There was rice too.")
        ))

        XCTAssertTrue(text.contains("There was rice too."))
        XCTAssertFalse(text.contains("They corrected it to"))
    }

    func testPriorMealsArePassedAsThisPersonsOwnPortions() {
        var withHistory = context
        withHistory.priorMeals = ["usual dal: 480 kcal, 22 g protein"]

        let text = userText(MealEstimator.messages(note: "", images: [], context: withHistory))
        XCTAssertTrue(text.contains("480 kcal"))
        XCTAssertTrue(text.contains("their portion sizes"))
    }

    // MARK: - The boundary

    func testTheSystemPromptKeepsTheNoteAboveThePhoto() {
        let system = MealEstimator.messages(note: "", images: [], context: context)
            .filter { $0.role == .system }
            .map(\.text)
            .joined()

        XCTAssertTrue(system.contains("note overrides the photo"))
        XCTAssertTrue(system.contains("confidence"), "an over-confident estimate is worse than a low one")
    }

    func testSummaryRoundsUpTheItemsAndTheTotals() {
        let summary = MealEstimator.summarise(prior)
        XCTAssertTrue(summary.contains("Dal"))
        XCTAssertTrue(summary.contains("1 bowl"))
        XCTAssertTrue(summary.contains("620 kcal"))
        XCTAssertTrue(summary.contains("180 mg calcium"), "calcium is in the plan for a reason")
    }

    // MARK: - What the photo leaves behind

    /// The image is never stored, so this sentence is the whole record of what was on the
    /// plate. If the model isn't asked for it, a row three months old is a column of numbers
    /// with nothing to check them against.
    func testTheModelIsAskedToDescribeWhatItSees() {
        let system = MealEstimator.messages(note: "", images: [], context: context)
            .filter { $0.role == .system }
            .map(\.text)
            .joined()

        XCTAssertTrue(system.contains("`described`"))
        XCTAssertTrue(system.contains("photo is deleted"))

        let properties = MealEstimator.schema.schema
        XCTAssertTrue("\(properties)".contains("described"), "and it has to be in the schema")
    }

    /// On a re-estimate the photo is long gone, so the description is the only account of
    /// the plate the second pass has.
    func testAReEstimateCarriesTheDescriptionForward() {
        var seen = prior
        seen.described = "A steel bowl of yellow dal with two rotis."

        let text = userText(MealEstimator.messages(
            note: "dal",
            images: [],
            context: context,
            revision: .init(previous: seen, corrected: nil, addedDetail: "There was rice too.")
        ))

        XCTAssertTrue(text.contains("steel bowl of yellow dal"))
    }

    // MARK: - Decoding a real answer

    /// A schema is a request, not a guarantee: free models drop fields. Losing the whole
    /// estimate because one key is missing helps nobody when the kcal figure is right there.
    func testAnAnswerMissingFieldsStillDecodes() throws {
        let estimate = try OpenRouterClient.decode(
            MealEstimate.self, from: #"{"kcal": 620, "proteinG": 24}"#
        )

        XCTAssertEqual(estimate.kcal, 620)
        XCTAssertEqual(estimate.proteinG, 24)
        XCTAssertEqual(estimate.calciumMg, 0)
        XCTAssertEqual(estimate.confidence, .low, "an absent confidence is not a high one")
        XCTAssertTrue(estimate.items.isEmpty)
        XCTAssertEqual(estimate.described, "")
    }

    /// Rows written before `described` existed have to keep decoding — that's the whole
    /// reason the estimate lives in a text column rather than in schema'd properties.
    func testAnEstimateStoredBeforeTheDescriptionExistedStillDecodes() throws {
        let old = #"""
        {"items":[],"kcal":620,"proteinG":24,"carbsG":70,"fatG":22,"calciumMg":180,
         "confidence":"medium","uncertainty":"Couldn't tell how much ghee."}
        """#
        let estimate = try OpenRouterClient.decode(MealEstimate.self, from: old)

        XCTAssertEqual(estimate.kcal, 620)
        XCTAssertEqual(estimate.described, "")
    }

    func testAnUnreadableItemListDoesNotCostTheTotals() throws {
        let estimate = try OpenRouterClient.decode(
            MealEstimate.self, from: #"{"items": "one bowl of dal", "kcal": 620}"#
        )

        XCTAssertEqual(estimate.kcal, 620)
        XCTAssertTrue(estimate.items.isEmpty)
    }

    func testAModelAnswerDecodesIntoAnEstimate() throws {
        let reply = """
        ```json
        {
          "items": [{"name": "Dal", "portion": "1 bowl", "kcal": 300, "proteinG": 14}],
          "kcal": 620, "proteinG": 24, "carbsG": 70, "fatG": 22, "calciumMg": 180,
          "confidence": "medium", "uncertainty": "Couldn't tell how much ghee."
        }
        ```
        """
        let estimate = try OpenRouterClient.decode(MealEstimate.self, from: reply)

        XCTAssertEqual(estimate.kcal, 620)
        XCTAssertEqual(estimate.confidence, .medium)
        XCTAssertEqual(estimate.items.first?.name, "Dal")
    }
}
