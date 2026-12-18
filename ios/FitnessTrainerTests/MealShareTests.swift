import XCTest
@testable import FitnessTrainer

/// Dividing a dish nobody ate alone, and keeping both numbers afterwards.
final class MealShareTests: XCTestCase {

    private func userText(_ messages: [OpenRouterClient.Message]) -> String {
        messages.filter { $0.role == .user }.map(\.text).joined(separator: "\n")
    }

    private func dish(kcal: Int, protein: Int = 0, calcium: Int = 0) -> Nutrients {
        Nutrients(kcal: kcal, protein: protein, carbs: 0, fat: 0, calciumMg: calcium)
    }

    // MARK: - The divide

    func testAnEvenSplitIsTheDefaultAndDividesEvenly() {
        XCTAssertEqual(MealShare.even(among: 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MealShare.even(among: 4), 0.25, accuracy: 0.0001)
        let mine = MealShare.portion(of: dish(kcal: 800, protein: 40), share: MealShare.even(among: 2))
        XCTAssertEqual(mine.kcal, 400)
        XCTAssertEqual(mine.macros.protein, 20)
    }

    func testTheShareRoundsToNearestRatherThanDown() {
        // Three truncated halves across a day is a visible drift in the one number the app
        // is really counting.
        XCTAssertEqual(MealShare.portion(of: dish(kcal: 605), share: 0.5).kcal, 303)
    }

    func testCalciumIsSharedLikeEverythingElse() {
        // It was in the dish. A micronutrient tracked for bone density is not exempt from
        // having been eaten by two people.
        let mine = MealShare.portion(of: dish(kcal: 800, calcium: 300), share: 0.5)
        XCTAssertEqual(mine.calciumMg, 150)
    }

    func testAShareIsNeverBiggerThanTheDishOrSmallEnoughToBeNoise() {
        XCTAssertEqual(MealShare.fraction(1.8), 1, accuracy: 0.0001)
        XCTAssertEqual(MealShare.fraction(-0.4), MealShare.minimumShare, accuracy: 0.0001)
        XCTAssertEqual(MealShare.portion(of: dish(kcal: 800), share: 4).kcal, 800)
    }

    func testAnUnevenShareIsTheWholePoint() {
        // Portions at a table are never actually equal, which is why this is a slider and
        // not a division by the number of people.
        XCTAssertEqual(MealShare.portion(of: dish(kcal: 1000), share: 0.7).kcal, 700)
    }

    func testASoloPlateIsUntouchedByTheDivide() {
        XCTAssertEqual(MealShare.portion(of: dish(kcal: 617, protein: 33), share: 1), dish(kcal: 617, protein: 33))
    }

    // MARK: - Both numbers survive

    func testTheDishAndTheShareBothSurviveARoundTrip() throws {
        // "Store both numbers: the dish total and the user's share. Only the share counts
        // against the day; the total is what makes the estimate re-checkable later."
        var estimate = MealEstimate(kcal: 400, proteinG: 20, described: "a biryani for two")
        estimate.sharedWith = 2
        estimate.share = 0.5
        estimate.dish = dish(kcal: 800, protein: 40)

        let json = String(data: try JSONEncoder().encode(estimate), encoding: .utf8) ?? ""
        let back = try OpenRouterClient.decode(MealEstimate.self, from: json)

        XCTAssertEqual(back.nutrients.kcal, 400, "the share is what counts against the day")
        XCTAssertEqual(back.dish.kcal, 800, "and the whole dish is what makes it checkable")
        XCTAssertEqual(back.sharedWith, 2)
        XCTAssertEqual(back.share, 0.5, accuracy: 0.0001)
    }

    func testAnUnsharedMealWritesNoneOfIt() throws {
        // Three keys saying "1 person, all of it, no dish" on every meal ever logged is
        // noise in the record and in the log export.
        let json = String(data: try JSONEncoder().encode(MealEstimate(kcal: 500)), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("sharedWith"))
        XCTAssertFalse(json.contains("dish"))
    }

    func testARowWrittenBeforeSharedMealsExistedStillDecodes() throws {
        // The estimate is JSON in a text column precisely so it can grow without a store
        // migration, which only works if a missing key is survivable.
        let back = try OpenRouterClient.decode(
            MealEstimate.self, from: #"{"kcal":620,"proteinG":30,"described":"dal"}"#
        )
        XCTAssertEqual(back.sharedWith, 1)
        XCTAssertEqual(back.share, 1, accuracy: 0.0001)
        XCTAssertEqual(back.dish, .zero)
        XCTAssertFalse(back.isShared)
    }

    // MARK: - Folding an answer in

    func testASharedAnswerBecomesTheDishAndTheDayGetsAPartOfIt() {
        let answer = MealEstimate(kcal: 900, proteinG: 60, described: "a biryani for the table")
        let folded = MealShare.applying(answer, sharedWith: 3, share: 0.5)

        XCTAssertEqual(folded.dish.kcal, 900, "what the model was asked for is the whole dish")
        XCTAssertEqual(folded.nutrients.kcal, 450, "and only a part of it was eaten")
        XCTAssertEqual(folded.described, answer.described)
    }

    func testAnUnsharedAnswerIsLeftExactlyAsItCame() {
        let answer = MealEstimate(kcal: 620, proteinG: 31)
        let folded = MealShare.applying(answer, sharedWith: 1, share: 1)

        XCTAssertEqual(folded.nutrients.kcal, 620)
        XCTAssertEqual(folded.dish, .zero, "there is no dish to keep beside a plate that was one person's")
    }

    func testTheSharingSurvivesAFreshAnswer() {
        // The model is never asked how many people are eating and could not see it if it
        // were, so a new estimate has nothing to say about it.
        let folded = MealShare.applying(MealEstimate(kcal: 800), sharedWith: 4, share: 0.3)
        XCTAssertEqual(folded.sharedWith, 4)
        XCTAssertEqual(folded.share, 0.3, accuracy: 0.0001)
    }

    // MARK: - What gets stored

    func testASharedMealTypedInByHandStillStoresItsDish() {
        // Otherwise reopening it is a divided number with nothing left to divide.
        var typed = MealEstimate(kcal: 400)
        typed.sharedWith = 2
        typed.share = 0.5
        typed.dish = dish(kcal: 800)

        let record = MealShare.record(for: typed, original: nil)

        XCTAssertEqual(record?.dish.kcal, 800)
        XCTAssertEqual(record?.sharedWith, 2)
    }

    func testAModelsOwnAnswerIsWhatIsStoredBesideTheSharing() {
        var corrected = MealEstimate(kcal: 500)
        corrected.sharedWith = 2
        corrected.share = 0.5
        corrected.dish = dish(kcal: 1000)
        let answered = MealEstimate(kcal: 900, described: "a biryani")

        let record = MealShare.record(for: corrected, original: answered)

        XCTAssertEqual(record?.described, "a biryani", "the model's untouched answer survives")
        XCTAssertEqual(record?.dish.kcal, 1000, "with the plate's own facts alongside it")
    }

    func testAnUnsharedMealStoresNothingItWouldNotHaveStoredBefore() {
        XCTAssertNil(MealShare.record(for: MealEstimate(kcal: 500), original: nil))
    }

    func testUnSharingStripsTheSharingRatherThanLeavingItOnTheRecord() {
        // The bug this pins is a double-count. A record still claiming three ways, against a
        // row whose columns are now the whole dish, reads back as "the day is counting a
        // third of this" — while the day has been counting all of it since the save.
        var wasShared = MealEstimate(kcal: 900, described: "a biryani")
        wasShared.sharedWith = 3
        wasShared.share = 1.0 / 3
        wasShared.dish = dish(kcal: 900)

        let solo = MealEstimate(kcal: 900, described: "a biryani")
        let record = MealShare.record(for: solo, original: wasShared)

        XCTAssertEqual(record?.sharedWith, 1)
        XCTAssertEqual(record?.share ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(record?.dish, .zero)
        XCTAssertEqual(record?.described, "a biryani", "the model's own answer is not collateral")
    }

    func testARecordThatWasNeverSharedIsHandedBackUntouched() {
        let answered = MealEstimate(kcal: 620, described: "dal")
        XCTAssertEqual(MealShare.record(for: MealEstimate(kcal: 620), original: answered), answered)
    }

    // MARK: - A shared plate, said back to the model

    func testARepeatEstimateQuotesTheDishAndNotTheShare() {
        // Otherwise one message says "estimate the whole dish" and the next says "you
        // previously answered" a third of it, and the second estimate comes back a third
        // the size of the first.
        var shared = MealEstimate(kcal: 300, proteinG: 20, described: "a biryani for the table")
        shared.sharedWith = 3
        shared.share = 1.0 / 3
        shared.dish = dish(kcal: 900, protein: 60)

        let said = MealEstimator.summarise(shared)

        XCTAssertTrue(said.contains("900 kcal"), "the dish is what the model answered about")
        XCTAssertFalse(said.contains("300 kcal"), "the share is not something it ever said")
        XCTAssertTrue(said.contains("split 3 ways"))
    }

    func testAnUnsharedPlateIsQuotedExactlyAsBefore() {
        let said = MealEstimator.summarise(MealEstimate(kcal: 620, proteinG: 31))
        XCTAssertTrue(said.contains("620 kcal"))
        XCTAssertFalse(said.contains("split"))
    }

    // MARK: - Zero is not a value

    func testTypingCalciumDownToZeroLeavesAnEmptyValue() {
        // `Micros` drops zeros so "calcium 0" and "no calcium" are one thing, and
        // "is there a dish here" is decided by exactly that comparison.
        var plate = dish(kcal: 0, calcium: 300)
        plate.calciumMg = 0
        XCTAssertTrue(plate.isEmpty)
        XCTAssertEqual(plate, .zero)
    }

    func testAStoredZeroDecodesBackToNothing() throws {
        let back = try OpenRouterClient.decode(
            MealEstimate.self, from: #"{"kcal":0,"calciumMg":0}"#
        )
        XCTAssertTrue(back.nutrients.isEmpty)
    }

    // MARK: - What the model is asked

    func testASharedDishIsAskedForWholeRatherThanPortioned() {
        // What a photo can show is the dish. How much of it one person ate is the one thing
        // it cannot, so the model is never asked to guess it.
        let context = MealEstimator.Context(
            targets: dish(kcal: 2050, protein: 140), slot: "dinner", plannedMeal: "",
            eatenSoFar: .zero, sharedWith: 3
        )
        let prompt = userText(MealEstimator.messages(note: "", images: [], context: context))

        XCTAssertTrue(prompt.contains("shared between 3 people"))
        XCTAssertTrue(prompt.contains("whole dish"))
    }

    func testAnOrdinaryPlateSaysNothingAboutSharing() {
        let context = MealEstimator.Context(
            targets: dish(kcal: 2050, protein: 140), slot: "dinner", plannedMeal: "",
            eatenSoFar: .zero
        )
        let prompt = userText(MealEstimator.messages(note: "", images: [], context: context))

        XCTAssertFalse(prompt.contains("shared between"))
    }
}
