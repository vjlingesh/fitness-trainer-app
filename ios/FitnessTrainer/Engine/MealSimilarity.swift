import Foundation

/// How alike two meals are, judged on what was written about them. Pure: text in, an
/// ordering out.
///
/// The point is not search. It is that most days are repeats, and a meal eaten before has
/// already been estimated, corrected and paid for — so the same plate should cost neither a
/// second API call nor a second round of typing. Slot matching alone can't find it: "dal and
/// two rotis" at dinner is the same food as "dal, rotis" at lunch, and "protein shake" at
/// dinner is not the same as anything else eaten at dinner.
///
/// Deliberately not embeddings. The corpus is one person's own meals, a few hundred rows of
/// short domestic English, and the thing being matched is a repeated dish rather than a
/// paraphrase. Overlapping words find it; a vector store would be a dependency, a migration
/// and a background job to find the same rows.
enum MealSimilarity {

    /// Words that appear in every second meal note and so separate nothing.
    ///
    /// Kept short on purpose. A stop list that grows starts eating the words that carry the
    /// dish — "oil" and "ghee" look like filler and are exactly what distinguishes two
    /// otherwise identical plates.
    static let stopWords: Set<String> = [
        "and", "the", "with", "some", "for", "from", "this", "that", "was", "were", "had",
        "has", "have", "are", "its", "plus", "then", "there", "here", "very", "quite",
        "bit", "lot", "ate", "eaten", "meal", "plate", "bowl", "little", "much", "more",
    ]

    /// One row's worth of what a past meal is, as plain values.
    ///
    /// Carries no `MealLog` on purpose — this file is reachable from the tests without a
    /// store, and the store's job is to turn rows into these.
    struct Candidate: Equatable, Identifiable {
        var id: UUID
        var slot: String
        /// Everything written about the meal: the model's description and the user's note,
        /// already joined. Both, not one — the description says what was seen and the note
        /// says what wasn't.
        var text: String
        /// True once a number in it was fixed by hand, which is what makes it evidence.
        var edited: Bool
        var date: Date

        init(id: UUID, slot: String, text: String, edited: Bool = false, date: Date = .distantPast) {
            self.id = id
            self.slot = slot
            self.text = text
            self.edited = edited
            self.date = date
        }
    }

    /// A candidate with the number that put it where it is.
    struct Match: Equatable, Identifiable {
        var candidate: Candidate
        /// Word overlap alone, 0...1 — not the ranking figure, which also weighs the slot
        /// and whether the row was corrected. This one is what the threshold is applied to,
        /// so "close enough to offer" never means "same slot, no words in common".
        var similarity: Double

        var id: UUID { candidate.id }
    }

    /// Below this, two meals share a word and are still different dinners.
    ///
    /// Half the words in common, which is what Dice reads as 0.5 — and the number is worked
    /// against the real arithmetic, because a floor justified by a wrong example is a floor
    /// that gets "corrected" later in the wrong direction. "dal and two rotis" tokenises to
    /// {dal, two, roti} and "dal and rice" to {dal, rice}, one word shared out of five, which
    /// is 0.40: a plausible-looking pair that is not the same plate, and the case that sets
    /// the floor. A genuine repeat clears it easily — "dal, rotis" against that same first
    /// note is 0.80, because the words that matter are the ones both notes bother to write.
    static let plausible = 0.5

    /// Same slot is evidence about portion, not about the dish, so it tips a close call and
    /// never wins one: the gap between a real match and a poor one is far wider than this.
    static let slotBonus = 0.15

    /// A corrected row is this person's own number rather than the model's, the same
    /// preference `LogStore.priorMeals` makes when there is no text to go on.
    static let editedBonus = 0.10

    /// The words a note comes down to.
    ///
    /// Lowercased, split on anything that isn't a letter or a digit, stop words dropped,
    /// and a trailing plural `s` removed so "rotis" and "roti" are one word. Two-letter
    /// tokens go as well — they are units and articles, never dishes.
    static func tokens(_ text: String) -> Set<String> {
        let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        var out: Set<String> = []
        for part in parts {
            var word = String(part)
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") {
                word.removeLast()
            }
            guard word.count > 2, !stopWords.contains(word) else { continue }
            out.insert(word)
        }
        return out
    }

    /// Word overlap, 0...1 — the Dice coefficient, which rewards a short note that matches
    /// entirely over a long one that happens to contain the same word.
    ///
    /// Zero when either side has nothing left after `tokens`, rather than the 1.0 that a
    /// set-equality shortcut would give two empty notes.
    static func score(_ a: String, _ b: String) -> Double {
        score(tokens(a), tokens(b))
    }

    /// The same measure over words already extracted, which is how the ranking avoids
    /// re-tokenising one query once per candidate.
    static func score(_ left: Set<String>, _ right: Set<String>) -> Double {
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        return 2 * Double(left.intersection(right).count) / Double(left.count + right.count)
    }

    /// Past meals that look like the one being written down, best first.
    ///
    /// Nothing is returned when the query has no words in it: an empty note matching
    /// everything equally is how a repeat list becomes a list of the last four meals
    /// wearing a similarity score. The caller falls back to plain recency for that case,
    /// which is honest about what it is.
    static func rank(
        query: String,
        slot: String,
        in candidates: [Candidate],
        limit: Int = 3,
        minimum: Double = plausible
    ) -> [Match] {
        let asked = tokens(query)
        guard !asked.isEmpty else { return [] }

        let scored = candidates.compactMap { candidate -> (Match, Double, Set<String>)? in
            let words = tokens(candidate.text)
            let similarity = score(asked, words)
            guard similarity >= minimum else { return nil }
            var weighted = similarity
            if candidate.slot == slot { weighted += slotBonus }
            if candidate.edited { weighted += editedBonus }
            return (Match(candidate: candidate, similarity: similarity), weighted, words)
        }

        let ordered = scored.sorted { left, right in
            if left.1 != right.1 { return left.1 > right.1 }
            return left.0.candidate.date > right.0.candidate.date
        }

        // One dish, offered once. A copied meal carries the original's note and description
        // forward, so the third time a dinner repeats it would otherwise fill all three
        // slots with the same sentence under three different dates — which is a list of one
        // option pretending to be a choice. The best-ranked wording of each dish survives.
        var seen: Set<Set<String>> = []
        return ordered.filter { seen.insert($0.2).inserted }.prefix(limit).map(\.0)
    }
}
