import Foundation
import XCTest
@testable import FitnessTrainer

/// The coach's context bundle and its boundaries.
///
/// What makes the tab worth having over any general assistant is that the plan rides in
/// front of every question. These check it's actually there, and that the two rules the
/// rest of the app already obeys — prehab is never dropped, pain ends at a physio — are
/// stated rather than hoped for.
final class CoachChatTests: XCTestCase {

    private let context = CoachChat.Context(
        phase: "phase 1 gym",
        today: "Thursday 31 July",
        session: "Upper strength",
        sessionDone: false,
        exposures: [(group: "back", done: 1, target: 2), (group: "quads", done: 2, target: 2)],
        sleepHours: [7.5, 6.0],
        targets: Nutrients(kcal: 2050, protein: 140, carbs: 200, fat: 65, calciumMg: 1200),
        eatenSoFar: Nutrients(kcal: 900, protein: 62, carbs: 90, fat: 30, calciumMg: 400),
        micronutrients: [
            .init(id: "calcium_mg", label: "Calcium", unit: "mg", target: 1200, ceiling: nil, note: ""),
            .init(id: "magnesium_mg", label: "Magnesium", unit: "mg", target: nil, ceiling: 350, note: ""),
        ]
    )

    func testTheContextBlockCarriesTodaysSessionExposuresSleepAndMacros() {
        let block = CoachChat.contextBlock(context)

        XCTAssertTrue(block.contains("Upper strength"))
        XCTAssertTrue(block.contains("not done yet"))
        XCTAssertTrue(block.contains("back 1/2"), "exposures are counted in slots, not sets")
        XCTAssertTrue(block.contains("7.5"))
        XCTAssertTrue(block.contains("2050 kcal"))
        XCTAssertTrue(block.contains("900 kcal"))
        XCTAssertTrue(block.contains("phase 1 gym"))
    }

    func testAFinishedSessionSaysSo() {
        var done = context
        done.sessionDone = true
        XCTAssertTrue(CoachChat.contextBlock(done).contains("— done"))
    }

    /// "How much have I had, and what can I have for lunch" is the question this tab gets
    /// asked most. Both halves of the answer are arithmetic, so they're stated rather than
    /// left for a small model to work out and get wrong.
    func testWhatIsLeftForTheDayIsStatedRatherThanImplied() {
        let block = CoachChat.contextBlock(context)

        XCTAssertTrue(block.contains("Macros left for the rest of today"))
        XCTAssertTrue(block.contains("1150 kcal"), "2050 target less 900 eaten")
        XCTAssertTrue(block.contains("78 g protein"), "140 target less 62 eaten")
    }

    func testAnOvershotTargetDoesNotReportNegativeHeadroom() {
        var over = context
        over.eatenSoFar = Nutrients(kcal: 2400, protein: 160, carbs: 260, fat: 90, calciumMg: 1400)

        let block = CoachChat.contextBlock(over)
        XCTAssertTrue(block.contains("Macros left for the rest of today: 0 kcal, 0 g protein"))
        XCTAssertFalse(block.contains("-350"), "'-350 kcal left' reads as a target, not an overshoot")
        XCTAssertFalse(block.contains("-20"))
    }

    func testTheMealsStillToComeAreListed() {
        var ahead = context
        ahead.mealsAhead = ["lunch — Dal and roti, about 600 kcal and 28 g protein"]

        XCTAssertTrue(CoachChat.contextBlock(ahead).contains("Dal and roti"))
    }

    /// The bug this whole type exists to prevent. Asked what macros were left, the coach
    /// answered with calcium — because the prompt listed calcium alongside protein and fat
    /// and nothing said otherwise.
    func testCalciumIsNeverPresentedAsAMacro() {
        let block = CoachChat.contextBlock(context)

        // The lines that report macro figures, not the one that names micronutrients in
        // order to disown them.
        let macroLines = block
            .split(separator: "\n")
            .filter { $0.contains("Daily macro targets") || $0.contains("Macros eaten")
                || $0.contains("Macros left") }
            .joined(separator: " ")
        XCTAssertFalse(macroLines.isEmpty, "the macro lines should be labelled as such")
        XCTAssertFalse(
            macroLines.lowercased().contains("calcium"),
            "calcium appears on a line about macros: \(macroLines)"
        )

        XCTAssertTrue(block.contains("NOT macros"), "and it's said outright")
        XCTAssertTrue(block.contains("Calcium 400 of 1200 mg"))
    }

    func testTheSystemPromptDefinesWhatAMacroIs() {
        XCTAssertTrue(CoachChat.systemPrompt.contains("\"Macros\" means protein, carbs and fat"))
    }

    /// Pills are most of the day's vitamin D and magnesium, so what's been swallowed has to
    /// reach the model — and a stack over its ceiling is worth saying without being asked.
    func testSupplementsAreReportedAndACeilingBreachIsFlagged() {
        var stacked = context
        stacked.fromSupplements = Nutrients(micros: .init(["magnesium_mg": 380]))

        let block = CoachChat.contextBlock(stacked)
        XCTAssertTrue(block.contains("From supplements already taken today"))
        XCTAssertTrue(block.contains("380 mg magnesium"))
        XCTAssertTrue(block.contains("over its 350 mg daily ceiling"))
    }

    func testAStackUnderItsCeilingIsNotFlagged() {
        var fine = context
        fine.fromSupplements = Nutrients(micros: .init(["magnesium_mg": 200]))

        XCTAssertFalse(CoachChat.contextBlock(fine).contains("daily ceiling"))
    }

    /// The three rules that aren't style. Prehab and the mobility timing are medical
    /// constraints the adaptive engine already refuses to break; the chat has no business
    /// suggesting around them, and it can't write anything either way.
    func testTheSystemPromptStatesTheHardBoundaries() {
        let prompt = CoachChat.systemPrompt

        XCTAssertTrue(prompt.contains("not medical advice"))
        XCTAssertTrue(prompt.contains("physio"))
        XCTAssertTrue(prompt.contains("Never suggest dropping prehab"))
        XCTAssertTrue(prompt.contains("spinal flexion"))
        XCTAssertTrue(prompt.contains("You cannot change the plan"))
        // The injury history that prehab exists for lives in the plan, not in this prompt, so
        // no specific condition is asserted here.
    }

    func testTheThreadFollowsTheTwoSystemMessages() {
        let messages = CoachChat.messages(
            context: context,
            thread: [.init(fromUser: true, text: "swap tonight?"), .init(fromUser: false, text: "yes")]
        )

        XCTAssertEqual(messages.map { $0.role }, [.system, .system, .user, .assistant])
        XCTAssertEqual(messages[2].text, "swap tonight?")
    }

    // MARK: - Trimming

    func testAShortThreadIsLeftAlone() {
        let thread = [CoachChat.Turn(fromUser: true, text: "hello")]
        XCTAssertEqual(CoachChat.trimmed(thread), thread)
    }

    /// One thread, trimmed — not a chat app with folders. Oldest goes first, because the
    /// question being asked now is the one that matters.
    func testALongThreadIsTrimmedFromTheOldestEnd() {
        let thread = (0..<50).map {
            CoachChat.Turn(fromUser: $0.isMultiple(of: 2), text: String(repeating: "x", count: 400))
        }
        let trimmed = CoachChat.trimmed(thread, budget: 1000)

        XCTAssertLessThan(trimmed.count, thread.count)
        XCTAssertEqual(trimmed.last, thread.last, "the newest turn is never the one dropped")
    }

    /// A single turn over budget still has to be sent — dropping it would mean the app
    /// silently refusing a long question rather than answering it.
    func testATurnLargerThanTheBudgetIsStillSent() {
        let thread = [CoachChat.Turn(fromUser: true, text: String(repeating: "x", count: 40_000))]
        XCTAssertEqual(CoachChat.trimmed(thread, budget: 100).count, 1)
    }
}
