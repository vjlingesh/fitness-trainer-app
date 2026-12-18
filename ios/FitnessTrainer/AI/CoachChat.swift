import Foundation

/// The prompt half of the coach tab.
///
/// Pure, like the rest of `AI/`: the view gathers the day from SwiftData and hands it over
/// as plain values. What makes this worth having over a general chatbot is the context
/// bundle — answers that know this week's plan rather than generic advice.
enum CoachChat {

    struct Context: Equatable {
        var phase: String
        var today: String                   // e.g. "Thursday, 31 July"
        var session: String                 // today's session title, or "Rest"
        var sessionDone: Bool
        /// muscle group -> (exposures this week, weekly target)
        var exposures: [(group: String, done: Int, target: Int)]
        var sleepHours: [Double]            // most recent nights, newest first
        var targets: Nutrients
        var eatenSoFar: Nutrients
        /// The micronutrient definitions, so amounts can be named and given their units
        /// without this file knowing any of them by name.
        var micronutrients: [Micronutrient] = []
        /// What the supplements already ticked off today contribute. Food is not the only
        /// source of a micronutrient and pretending otherwise understated the day.
        var fromSupplements: Nutrients = .zero
        /// Meals still to come today, so "what can I have for lunch" has something to work
        /// against rather than being answered from the daily total alone.
        var mealsAhead: [String] = []
        /// Meals eaten today on top of the plan rather than instead of part of it — logged
        /// rows with no planned meal behind them. Lets the coach say "plus two extras"
        /// instead of a total it can't otherwise explain.
        var adhocCount: Int = 0

        static func == (lhs: Context, rhs: Context) -> Bool {
            lhs.phase == rhs.phase && lhs.today == rhs.today && lhs.session == rhs.session
                && lhs.sessionDone == rhs.sessionDone && lhs.sleepHours == rhs.sleepHours
                && lhs.targets == rhs.targets && lhs.eatenSoFar == rhs.eatenSoFar
                && lhs.fromSupplements == rhs.fromSupplements
                && lhs.micronutrients == rhs.micronutrients && lhs.mealsAhead == rhs.mealsAhead
                && lhs.adhocCount == rhs.adhocCount
                && lhs.exposures.map { [$0.group, "\($0.done)", "\($0.target)"] }
                    == rhs.exposures.map { [$0.group, "\($0.done)", "\($0.target)"] }
        }
    }

    /// The boundary the model is not allowed to cross, stated as a rule rather than a hope.
    ///
    /// Two of these matter more than the rest and are the same rules the adaptive engine
    /// already follows: prehab work is never suggested away, and anything about pain or
    /// medication ends at a physio rather than in an opinion.
    static let systemPrompt = """
    You are a training and nutrition assistant inside a personal fitness app. You answer \
    questions about this person's own plan, which you are given below.

    About them: their goals, phase and any injury history or cautions are in the plan \
    context below. Do not assume conditions the plan does not state.

    Hard rules:
    - This is an educational plan, not medical advice. Any question about pain, injury, \
    medication or a symptom ends with seeing a physio or a doctor. Say that plainly and \
    early, not as a footnote.
    - Never suggest dropping prehab or mobility work. It is in the plan for a reason, \
    and it stays in even when the session is cut short.
    - Nothing in the morning mobility block may load spinal flexion, and it belongs an hour \
    after waking — discs are at their most hydrated then and bending stress is at its \
    highest. Don't suggest moving it earlier.
    - You cannot change the plan, tick anything off, or log anything. You answer; they act. \
    If they ask you to log something, tell them which screen does it.
    - Be brief. Two or three short paragraphs at most, no bulleted preamble, no restating \
    the question. If a number from their plan answers it, lead with the number.
    - "Macros" means protein, carbs and fat. Calcium, magnesium, vitamin D and the rest are \
    micronutrients: report them only when asked about them, or when one is over its ceiling.
    """

    /// The day, as a block the model reads before the question.
    static func contextBlock(_ context: Context) -> String {
        var lines = [
            "Today: \(context.today)",
            "Phase: \(context.phase)",
            "Today's session: \(context.session)\(context.sessionDone ? " — done" : " — not done yet")",
        ]

        if !context.exposures.isEmpty {
            let owed = context.exposures
                .map { "\($0.group) \($0.done)/\($0.target)" }
                .joined(separator: ", ")
            lines.append("Muscle exposures this week (done/target): \(owed)")
        }

        if !context.sleepHours.isEmpty {
            let nights = context.sleepHours.map { String(format: "%.1f", $0) }.joined(separator: ", ")
            lines.append("Recent sleep, newest first: \(nights) hours")
        }

        // Macros and micronutrients are stated separately and labelled as such. Listing
        // calcium alongside protein and fat was all it took for the coach to start calling
        // it a macronutrient when asked what macros were left.
        let remaining = context.eatenSoFar.remaining(of: context.targets)
        lines.append("Daily macro targets: \(context.targets.macroSummary)")
        lines.append("Macros eaten so far today: \(context.eatenSoFar.macroSummary)")
        // Stated rather than left to be worked out: the arithmetic is the answer to the most
        // common question this tab gets, and a small model shouldn't have to do it.
        lines.append("Macros left for the rest of today: \(remaining.macroSummary)")

        let micronutrients = context.micronutrients
        if !micronutrients.isEmpty {
            let targeted = micronutrients.filter { $0.target != nil }
            if !targeted.isEmpty {
                lines.append(
                    "Micronutrients (these are NOT macros — don't report them when asked "
                    + "about macros): "
                    + targeted.map { nutrient in
                        let eaten = context.eatenSoFar.micros[nutrient.id]
                        return "\(nutrient.label) \(eaten) of \(nutrient.target ?? 0) \(nutrient.unit)"
                    }.joined(separator: ", ")
                )
            }
            let taken = context.fromSupplements
            if !taken.micros.isEmpty {
                lines.append(
                    "From supplements already taken today: " + taken.microSummary(micronutrients)
                )
                let over = micronutrients.compactMap { nutrient -> String? in
                    guard let ceiling = nutrient.ceiling, taken.micros[nutrient.id] > ceiling
                    else { return nil }
                    return "\(nutrient.label) \(taken.micros[nutrient.id]) \(nutrient.unit) "
                        + "is over its \(ceiling) \(nutrient.unit) daily ceiling"
                }
                if !over.isEmpty {
                    lines.append("Worth flagging unprompted: " + over.joined(separator: "; "))
                }
            }
        }

        if !context.mealsAhead.isEmpty {
            lines.append("Still to eat today, per the plan: \(context.mealsAhead.joined(separator: "; "))")
        }

        if context.adhocCount > 0 {
            let noun = context.adhocCount == 1 ? "item" : "items"
            lines.append("Also ate \(context.adhocCount) unplanned \(noun) today, not on the plan")
        }

        return "Their plan right now:\n" + lines.map { "- \($0)" }.joined(separator: "\n")
    }

    /// System prompt, context, then the thread.
    ///
    /// The context rides in its own system message rather than being glued to the first
    /// question, so it stays current as the thread grows — the plan on day five of a
    /// conversation is not the plan it opened with.
    static func messages(context: Context, thread: [Turn]) -> [OpenRouterClient.Message] {
        [.system(systemPrompt), .system(contextBlock(context))]
            + thread.map { $0.fromUser ? .user($0.text) : .assistant($0.text) }
    }

    /// One line of the conversation, independent of how it's stored.
    struct Turn: Equatable {
        var fromUser: Bool
        var text: String
    }

    /// Trim the thread to roughly a token budget, oldest first.
    ///
    /// One thread, trimmed — not a chat app with folders. Four characters to the token is
    /// the usual rough conversion and it doesn't need to be better than rough: the budget
    /// exists to stop an unbounded thread, not to fill a context window exactly.
    static func trimmed(_ thread: [Turn], budget: Int = 6000) -> [Turn] {
        var kept: [Turn] = []
        var used = 0
        for turn in thread.reversed() {
            used += turn.text.count / 4 + 8
            if used > budget, !kept.isEmpty { break }
            kept.append(turn)
        }
        return kept.reversed()
    }
}
