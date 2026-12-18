import Foundation
import SwiftData

/// Dumps everything the phone has recorded into one JSON file.
///
/// This is the hand-off back to the repo: save or AirDrop the file, drop it into
/// `logs/`, and the plan can be revised from what actually happened, including the notes
/// taken mid-workout.
enum LogExport {

    struct Payload: Codable {
        let exportedAt: String
        let planGenerated: String
        let sessions: [Session]
        let supplementTicks: [Tick]
        let mealTicks: [Tick]
        let meals: [Meal]
        let sleep: [Night]

        /// One logged meal, as text.
        ///
        /// Both numbers travel: `estimate` is the model's untouched answer, and the macros
        /// beside it are what they were corrected to. The pair is the record — either
        /// alone is an unfalsifiable claim. The photo does not travel and has no reason to:
        /// it's swept from the phone within a fortnight and the audit trail is the text.
        ///
        /// Nothing here can reach the OpenRouter key. It lives in the Keychain rather than
        /// in SwiftData precisely so this encoder has nothing to find.
        struct Meal: Codable {
            let id: String
            let day: String
            let at: String
            let slot: String
            let mealID: String
            let note: String
            let kcal: Int
            let proteinG: Int
            let carbsG: Int
            let fatG: Int
            let calciumMg: Int
            let confidence: String
            let source: String
            let model: String
            let edited: Bool
            let items: String
            let estimate: String
        }

        /// One night, keyed by the morning it ended on. Half-filled rows are normal.
        struct Night: Codable {
            let day: String
            let sleepAt: String?
            let wakeAt: String?
            let hours: Double?
        }

        struct Session: Codable {
            let id: String
            let date: String
            let dayKey: String
            let title: String
            let kind: String
            let muscles: [String]
            let done: Bool
            let wasSwapped: Bool
            let reason: String
            let note: String
            let sets: [Set]
            let exerciseNotes: [Note]
        }

        struct Set: Codable {
            let exerciseID: String
            let exerciseName: String
            let setIndex: Int
            let weight: Double
            let reps: Int
        }

        struct Note: Codable {
            let exerciseID: String
            let text: String
            let date: String
        }

        struct Tick: Codable {
            let id: String
            let day: String
        }
    }

    static func build(context: ModelContext, planGenerated: String) throws -> Payload {
        let sessions = try context.fetch(FetchDescriptor<SessionLog>(sortBy: [SortDescriptor(\.date)]))
        let sets = try context.fetch(FetchDescriptor<SetLog>(sortBy: [SortDescriptor(\.setIndex)]))
        let notes = try context.fetch(FetchDescriptor<ExerciseNote>(sortBy: [SortDescriptor(\.date)]))
        let supplements = try context.fetch(FetchDescriptor<SupplementTick>(sortBy: [SortDescriptor(\.date)]))
        let meals = try context.fetch(FetchDescriptor<MealTick>(sortBy: [SortDescriptor(\.date)]))
        let mealLogs = try context.fetch(FetchDescriptor<MealLog>(sortBy: [SortDescriptor(\.date)]))
        let nights = try context.fetch(FetchDescriptor<SleepLog>(sortBy: [SortDescriptor(\.dayKey)]))

        let setsBySession = Dictionary(grouping: sets, by: \.sessionID)
        let notesBySession = Dictionary(grouping: notes, by: \.sessionID)
        let stamp = ISO8601DateFormatter()

        return Payload(
            exportedAt: stamp.string(from: .now),
            planGenerated: planGenerated,
            sessions: sessions.map { session in
                Payload.Session(
                    id: session.id.uuidString,
                    date: PlanDates.isoDay.string(from: session.date),
                    dayKey: session.dayKey,
                    title: session.slotTitle,
                    kind: session.kind,
                    muscles: session.muscles,
                    done: session.done,
                    wasSwapped: session.wasSwapped,
                    reason: session.reason,
                    note: session.note,
                    sets: (setsBySession[session.id] ?? []).map {
                        Payload.Set(
                            exerciseID: $0.exerciseID,
                            exerciseName: $0.exerciseName,
                            setIndex: $0.setIndex,
                            weight: $0.weight,
                            reps: $0.reps
                        )
                    },
                    exerciseNotes: (notesBySession[session.id] ?? []).map {
                        Payload.Note(
                            exerciseID: $0.exerciseID,
                            text: $0.text,
                            date: stamp.string(from: $0.date)
                        )
                    }
                )
            },
            supplementTicks: supplements.map { Payload.Tick(id: $0.supplementID, day: $0.dayKey) },
            mealTicks: meals.map { Payload.Tick(id: $0.mealID, day: $0.dayKey) },
            meals: mealLogs.map {
                Payload.Meal(
                    id: $0.id.uuidString,
                    day: $0.dayKey,
                    at: stamp.string(from: $0.date),
                    slot: $0.slot,
                    mealID: $0.mealID,
                    note: $0.note,
                    kcal: $0.kcal,
                    proteinG: $0.proteinG,
                    carbsG: $0.carbsG,
                    fatG: $0.fatG,
                    calciumMg: $0.calciumMg,
                    confidence: $0.confidence,
                    source: $0.source,
                    model: $0.modelID,
                    edited: $0.edited,
                    items: $0.itemsJSON,
                    estimate: $0.estimateJSON
                )
            },
            sleep: nights.map {
                Payload.Night(
                    day: $0.dayKey,
                    sleepAt: $0.sleepAt.map(stamp.string(from:)),
                    wakeAt: $0.wakeAt.map(stamp.string(from:)),
                    hours: $0.hours
                )
            }
        )
    }

    /// Write the export to a temporary file and return its URL, ready for the share sheet.
    static func writeFile(context: ModelContext, planGenerated: String) throws -> URL {
        let payload = try build(context: context, planGenerated: planGenerated)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let name = "fitness-log-\(PlanDates.isoDay.string(from: .now)).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try encoder.encode(payload).write(to: url, options: .atomic)
        return url
    }
}
