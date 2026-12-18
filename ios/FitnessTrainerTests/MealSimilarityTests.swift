import XCTest
@testable import FitnessTrainer

/// Finding the meal that was already eaten, already estimated and already corrected.
final class MealSimilarityTests: XCTestCase {

    private func candidate(
        _ text: String, slot: String = "dinner", edited: Bool = false, daysAgo: Int = 1
    ) -> MealSimilarity.Candidate {
        MealSimilarity.Candidate(
            id: UUID(),
            slot: slot,
            text: text,
            edited: edited,
            date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
        )
    }

    // MARK: - Tokens

    func testPluralsAndSingularsAreTheSameWord() {
        XCTAssertEqual(MealSimilarity.tokens("two rotis"), MealSimilarity.tokens("two roti"))
    }

    func testADoubleSKeepsIt() {
        // "glass" is not the plural of "glas", and stripping it invents a word that then
        // matches nothing.
        XCTAssertTrue(MealSimilarity.tokens("a glass of milk").contains("glass"))
    }

    func testFillerWordsAndVeryShortOnesAreDropped() {
        XCTAssertEqual(MealSimilarity.tokens("had a bowl of the dal"), ["dal"])
    }

    func testTheWordsThatDistinguishTwoPlatesSurvive() {
        // The stop list is short on purpose: "oil" and "ghee" look like filler and are
        // exactly what separates two otherwise identical dinners.
        let words = MealSimilarity.tokens("dal with ghee and a lot of oil")
        XCTAssertTrue(words.contains("ghee"))
        XCTAssertTrue(words.contains("oil"))
    }

    // MARK: - Score

    func testTwoEmptyNotesAreNotAPerfectMatch() {
        XCTAssertEqual(MealSimilarity.score("", ""), 0)
        XCTAssertEqual(MealSimilarity.score("the and with", "some of that"), 0)
    }

    func testAShortNoteMatchingEntirelyBeatsALongOneContainingIt() {
        let exact = MealSimilarity.score("dal roti", "dal roti")
        let buried = MealSimilarity.score(
            "dal roti", "dal roti chicken curry salad yoghurt pickle rice"
        )
        XCTAssertEqual(exact, 1, accuracy: 0.0001)
        XCTAssertLessThan(buried, exact)
    }

    // MARK: - Rank

    func testTheSameDishInAnotherSlotStillMatches() {
        // Slot matching alone can't find this, which is the entire gap the text half fills.
        let lunch = candidate("dal and two rotis", slot: "lunch")
        let ranked = MealSimilarity.rank(
            query: "dal with two rotis", slot: "dinner", in: [lunch]
        )
        XCTAssertEqual(ranked.first?.candidate.id, lunch.id)
    }

    func testSlotOnlyTipsACloseCallAndNeverWinsOne() {
        let sameSlotWrongFood = candidate("grilled chicken salad", slot: "dinner")
        let otherSlotSameFood = candidate("dal and two rotis", slot: "lunch")
        let ranked = MealSimilarity.rank(
            query: "dal and two rotis", slot: "dinner",
            in: [sameSlotWrongFood, otherSlotSameFood]
        )
        XCTAssertEqual(ranked.first?.candidate.id, otherSlotSameFood.id)
        XCTAssertEqual(ranked.count, 1, "the wrong food isn't a plausible repeat at any slot")
    }

    func testACorrectedRowWinsATieAgainstAnUneditedOne() {
        // Same preference `LogStore.priorMeals` already makes: a number the user fixed by
        // hand is evidence, the model's untouched one is its own opinion handed back.
        let untouched = candidate("dal and two rotis", daysAgo: 1)
        let corrected = candidate("dal and two rotis", edited: true, daysAgo: 9)
        let ranked = MealSimilarity.rank(
            query: "dal and two rotis", slot: "dinner", in: [untouched, corrected]
        )
        XCTAssertEqual(ranked.first?.candidate.id, corrected.id)
    }

    func testARecentRowWinsAnOtherwiseExactTie() {
        let older = candidate("dal and two rotis", daysAgo: 20)
        let newer = candidate("dal and two rotis", daysAgo: 2)
        let ranked = MealSimilarity.rank(
            query: "dal and two rotis", slot: "dinner", in: [older, newer]
        )
        XCTAssertEqual(ranked.first?.candidate.id, newer.id)
    }

    func testOneSharedWordIsNotARepeat() {
        let ranked = MealSimilarity.rank(
            query: "chicken biryani", slot: "dinner",
            in: [candidate("chicken salad with olives and feta")]
        )
        XCTAssertTrue(ranked.isEmpty)
    }

    func testAnEmptyNoteOffersNothingRatherThanEverything() {
        // Otherwise the repeat list is the last four meals wearing a similarity score.
        // Asserted with the floor taken away, so it's the empty query that's doing the
        // work here and not the threshold happening to sit above zero.
        let ranked = MealSimilarity.rank(
            query: "", slot: "dinner", in: [candidate("dal and two rotis")], minimum: 0
        )
        XCTAssertTrue(ranked.isEmpty)
    }

    func testTheSameSlotBreaksATieBetweenTwoEqualMatches() {
        // Same slot is evidence about portion, which is worth something once the dish
        // itself is a draw.
        let elsewhere = candidate("dal and two rotis", slot: "lunch", daysAgo: 1)
        let sameSlot = candidate("dal and two rotis", slot: "dinner", daysAgo: 1)
        let ranked = MealSimilarity.rank(
            query: "dal and two rotis", slot: "dinner", in: [elsewhere, sameSlot]
        )
        XCTAssertEqual(ranked.first?.candidate.id, sameSlot.id)
    }

    func testTheReportedSimilarityIsWordOverlapAloneNotTheRankingFigure() {
        // The threshold is applied to this number, so "same slot, no words in common" can
        // never be dragged over the line by the bonuses.
        let ranked = MealSimilarity.rank(
            query: "dal and two rotis", slot: "dinner",
            in: [candidate("dal and two rotis", edited: true)]
        )
        XCTAssertEqual(ranked.first?.similarity ?? 0, 1, accuracy: 0.0001)
    }

    func testAPlausibleLookingPairThatIsNotTheSamePlateIsRejected() {
        // The case the floor is set by: one word shared out of five. Pinned with the real
        // arithmetic, because a constant justified by a wrong example gets "corrected" in
        // the wrong direction later.
        XCTAssertEqual(MealSimilarity.score("dal and two rotis", "dal and rice"), 0.4, accuracy: 0.0001)
        XCTAssertTrue(
            MealSimilarity.rank(
                query: "dal and two rotis", slot: "dinner", in: [candidate("dal and rice")]
            ).isEmpty
        )
    }

    func testARealRepeatClearsTheFloorComfortably() {
        XCTAssertEqual(MealSimilarity.score("dal and two rotis", "dal, rotis"), 0.8, accuracy: 0.0001)
    }

    func testOneDishIsOfferedOnce() {
        // A copy carries the original's wording forward, so a thrice-repeated dinner would
        // otherwise fill every slot with the same sentence under three different dates.
        let offered = MealSimilarity.rank(
            query: "dal and two rotis",
            slot: "dinner",
            in: [
                candidate("dal and two rotis", daysAgo: 1),
                candidate("dal and two rotis", daysAgo: 4),
                candidate("dal and two rotis with extra ghee", daysAgo: 6),
            ]
        )
        XCTAssertEqual(offered.count, 2, "two wordings, not three dates")
        XCTAssertEqual(offered.first?.candidate.date.timeIntervalSinceNow ?? 0,
                       Calendar.current.date(byAdding: .day, value: -1, to: .now)!.timeIntervalSinceNow,
                       accuracy: 1,
                       "and the best-ranked wording of each is the one kept")
    }

    // MARK: - What a copied meal is

    func testACopyOfAModelEstimateIsARepeatAndNotAFreshCall() {
        XCTAssertEqual(MealProvenance.forCopy(of: "ai"), MealLog.repeatSource)
        XCTAssertEqual(MealProvenance.forCopy(of: MealLog.repeatSource), MealLog.repeatSource)
    }

    func testACopyOfAHandTypedMealIsStillHandTyped() {
        // `repeat` claims the numbers came from a model. Nothing did here, and the row's
        // `modelID` is empty and always will be.
        XCTAssertEqual(MealProvenance.forCopy(of: "manual"), "manual")
    }

    func testACopyIsNeverACorrection() {
        // Copying `edited` forward turns one real correction into fresh evidence every time
        // the meal repeats — and both `priorMeals` and `editedBonus` read it as evidence.
        XCTAssertFalse(MealProvenance.copyIsACorrection)
    }

    func testEstimatingAfterACopyIsAFirstEstimateAndNotARevision() {
        // Otherwise the model is told it was corrected about a plate it never saw.
        XCTAssertFalse(
            MealProvenance.revises(provenance: MealLog.repeatSource, hasEstimate: true)
        )
        XCTAssertTrue(MealProvenance.revises(provenance: "ai", hasEstimate: true))
        XCTAssertFalse(MealProvenance.revises(provenance: "ai", hasEstimate: false))
    }

    // MARK: - What a past day is called

    /// "Same as Tuesday" only reads as a sentence if the day has a name a reader will
    /// picture correctly.
    func testTodayAndYesterdayGetTheirOwnWords() {
        let now = Date()
        XCTAssertEqual(PlanDates.relativeDayLabel(now, from: now), "today")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        XCTAssertEqual(PlanDates.relativeDayLabel(yesterday, from: now), "yesterday")
    }

    func testTheWeekJustGoneIsNamedByItsWeekday() {
        let now = Date()
        let threeDaysBack = Calendar.current.date(byAdding: .day, value: -3, to: now)!
        XCTAssertEqual(
            PlanDates.relativeDayLabel(threeDaysBack, from: now),
            DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: threeDaysBack) - 1]
        )
    }

    func testBeyondAWeekItBecomesADateRatherThanAnAmbiguousWeekday() {
        // "Tuesday" nine days back is a different Tuesday from the one the reader pictures.
        let now = Date()
        let nineDaysBack = Calendar.current.date(byAdding: .day, value: -9, to: now)!
        let label = PlanDates.relativeDayLabel(nineDaysBack, from: now)
        XCTAssertFalse(
            DateFormatter().weekdaySymbols.contains(label),
            "a weekday name that far back names a day the reader will get wrong"
        )
        XCTAssertTrue(label.contains(String(Calendar.current.component(.day, from: nineDaysBack))))
    }

    func testOnlyTheBestFewAreOffered() {
        // Eight genuinely different wordings of the same dinner, so it is the limit being
        // asserted here and not the one-dish-once rule above.
        let extras = ["ghee", "pickle", "curd", "salad", "papad", "chutney", "raita", "onion"]
        let many = extras.enumerated().map { index, extra in
            candidate("dal and two rotis with \(extra)", daysAgo: index + 1)
        }
        XCTAssertEqual(
            MealSimilarity.rank(query: "dal and two rotis", slot: "dinner", in: many).count, 3
        )
    }
}
