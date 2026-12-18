import Foundation
import SwiftData

/// Everything the phone owns. The plan is read-only; this is the mutable half.
///
/// Models are deliberately flat — sets point at their session by `sessionID` rather than
/// through a SwiftData relationship, which keeps the export encoder trivial and avoids
/// relationship migrations when the schema grows.

@Model
final class SessionLog {
    @Attribute(.unique) var id: UUID
    var date: Date
    var dayKey: String          // Mon ... Sun
    var slotTitle: String
    var kind: String            // strength | class | mobility | cardio | rest
    var muscles: [String]
    var done: Bool
    var note: String
    /// True when this session didn't happen as the plan or the adaptive engine had it —
    /// either an engine substitution, or the user's own swap. A user's swap sets this on
    /// *both* rows: the replacement session and the planned slot it stood down, since both
    /// genuinely participated in the swap. `reason` says which side each row was: "instead
    /// of X" on the replacement, "swapped for Y" on the planned slot. Week and log-export
    /// readers use this (not just `done`) to tell a deliberate swap apart from a plain miss.
    var wasSwapped: Bool
    var reason: String

    init(
        date: Date,
        slotTitle: String,
        kind: String,
        muscles: [String],
        done: Bool = false,
        note: String = "",
        wasSwapped: Bool = false,
        reason: String = ""
    ) {
        self.id = UUID()
        self.date = date
        self.dayKey = PlanDates.dayKey(date)
        self.slotTitle = slotTitle
        self.kind = kind
        self.muscles = muscles
        self.done = done
        self.note = note
        self.wasSwapped = wasSwapped
        self.reason = reason
    }

    /// Whether finishing this credited a *training* exposure, which is what pays down a
    /// weekly muscle deficit. Strength and booked classes only: a weekly target is counted
    /// in slot exposures of progressive-overload work, and a yin class is not one.
    ///
    /// Not the same question as `Slot.creditsExposure` in `Plan.swift` — that one is about
    /// a *planned* slot, computed Python-side, and is also true for a mobility slot that
    /// names exercise ids. A check about whether a session trained must use this one.
    var countsAsTraining: Bool { done && TrainingKinds.resistance.contains(kind) }

    /// Whether this put load through the muscles it names, which is what the body map
    /// asks. Broader on purpose — the map answers "was this touched recently", and hips
    /// worked in Active Yin should warm even though the class credits no training dose.
    /// A session naming no muscles (massage, meditation, the plunge) is neither.
    var countsAsLoad: Bool { done && !muscles.isEmpty }

    /// Flip `done`, and if that lands on `true` for a row that was swapped away, clear the
    /// swap record with it. A plain tick is the last word on whether a slot happened: once
    /// it's ticked done, "swapped for X" is no longer true of it, and a row that keeps both
    /// is claiming the slot happened and that something else happened instead of it.
    ///
    /// The clear is unconditional on where `wasSwapped` came from, which is safe only
    /// because of a guard that lives elsewhere: the other origin is
    /// `AdaptiveEngine.Session.isSwap`, persisted through `TodayView.toggleDone(_:session:)`
    /// and `WorkoutView` when the engine substitutes exercises to pay down a muscle
    /// deficit, and erasing *that* would destroy the engine's record of why. But an engine
    /// swap always rebuilds a non-empty exercise list, and `TodayView`'s "Mark done" button
    /// — the only caller that could reach this method with an engine-set `wasSwapped` — is
    /// gated behind `session.exercises.isEmpty`, so an engine swap always routes to "Start
    /// workout" instead and never calls this. If that guard ever moves, this clear needs to
    /// learn to tell the two origins apart.
    func toggleDone() {
        done.toggle()
        if done && wasSwapped {
            wasSwapped = false
            reason = ""
        }
    }
}

@Model
final class SetLog {
    var sessionID: UUID
    var exerciseID: String
    var exerciseName: String
    var setIndex: Int
    var weight: Double          // lb; 0 when the load isn't a weight
    var reps: Int
    var date: Date
    /// What this set was measured in: `weight` | `band` | `bodyweight`.
    ///
    /// Recorded per set rather than looked up from the catalog, because the same exercise is
    /// a dumbbell in the gym and a band at home — 27 of the 29 band exercises here are. A set
    /// that doesn't say which it was can't be compared to anything, and the catalog can change
    /// under a stored row where the row itself cannot.
    ///
    /// Defaults to `weight`, which is what every row written before this existed was — the
    /// logger could record nothing else. That default is also what makes this a lightweight
    /// schema change rather than the per-version rewrite the file header warns about: it adds
    /// attributes rather than changing one.
    var loadType: String = "weight"
    /// Which band, when `loadType` is `band`: X_LIGHT … X_HEAVY. Nil otherwise.
    ///
    /// Ordinal, not numeric, and **not comparable across band types** — a medium loop band and
    /// a medium flat band are different tensions and the catalog claims no equivalence.
    var bandTension: String?

    init(
        sessionID: UUID, exerciseID: String, exerciseName: String, setIndex: Int,
        weight: Double, reps: Int, date: Date = .now,
        loadType: String = "weight", bandTension: String? = nil
    ) {
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.setIndex = setIndex
        self.weight = weight
        self.reps = reps
        self.date = date
        self.loadType = loadType
        self.bandTension = bandTension
    }
}

/// A note taken mid-workout, attached to one exercise. Session-level notes live on
/// `SessionLog.note`.
@Model
final class ExerciseNote {
    var sessionID: UUID
    var exerciseID: String
    var text: String
    var date: Date

    init(sessionID: UUID, exerciseID: String, text: String, date: Date = .now) {
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.text = text
        self.date = date
    }
}

/// A hand-typed exercise the catalog doesn't have. Only created for genuinely custom
/// movements — picking an existing catalog exercise never creates one of these.
///
/// `id` is a stable slug of the name rather than a UUID: re-adding "Forearm Curl" a second
/// time must resolve to the same row, both so its history accumulates under one id and so
/// two custom entries with the same name don't silently fork into two exercises with
/// different PRs.
@Model
final class CustomExercise {
    @Attribute(.unique) var id: String
    var name: String
    var muscles: [String]
    var createdAt: Date

    init(id: String, name: String, muscles: [String], createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.muscles = muscles
        self.createdAt = createdAt
    }

    /// How `SessionResolver` sees a custom exercise — as an ordinary catalog entry with no
    /// instructions, since none were ever written for it.
    var asExercise: Exercise {
        Exercise(
            id: id, name: name, muscles: muscles, pattern: "extra",
            gym: name, home: name, prehabFor: [], homeEquipment: [], notes: ""
        )
    }

    static func slug(for name: String) -> String {
        let cleaned = name
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return "custom_\(cleaned.isEmpty ? UUID().uuidString : cleaned)"
    }
}

/// "Always include this exercise when this slot comes up again." Un-pinning removes the
/// row; history already logged under `exerciseID` is untouched — PRs and previous-sets key
/// on `exerciseID` alone and don't know or care whether a pin still exists.
@Model
final class PinnedExercise {
    @Attribute(.unique) var key: String
    var slotTitle: String
    var exerciseID: String
    var exerciseName: String
    var createdAt: Date

    init(slotTitle: String, exerciseID: String, exerciseName: String, createdAt: Date = .now) {
        self.key = PinnedExercise.key(slotTitle: slotTitle, exerciseID: exerciseID)
        self.slotTitle = slotTitle
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.createdAt = createdAt
    }

    static func key(slotTitle: String, exerciseID: String) -> String { "\(slotTitle)|\(exerciseID)" }
}

@Model
final class SupplementTick {
    var supplementID: String
    var dayKey: String          // yyyy-MM-dd, so one tick per supplement per day
    var date: Date

    init(supplementID: String, date: Date = .now) {
        self.supplementID = supplementID
        self.dayKey = PlanDates.isoDay.string(from: date)
        self.date = date
    }
}

@Model
final class MealTick {
    var mealID: String          // slot-name
    var dayKey: String          // yyyy-MM-dd
    var date: Date

    init(mealID: String, date: Date = .now) {
        self.mealID = mealID
        self.dayKey = PlanDates.isoDay.string(from: date)
        self.date = date
    }
}

/// A one-day change to when a planned event happens — "dinner's at 8 tonight, not 6".
///
/// Distinct from a tick: nothing here is done. `day.yaml` still owns the shape of every
/// day, and this overrides one event on one date. A recurring change belongs in the
/// catalog, not in a pile of these.
///
/// An absolute time rather than an offset from waking, because "8 tonight" means eight
/// o'clock, and an override never outlives the day it was made for.
@Model
final class DayShapeOverride {
    /// `dayKey|eventID`, so editing the same event twice replaces rather than accumulates.
    @Attribute(.unique) var key: String
    private(set) var dayKey: String              // yyyy-MM-dd
    private(set) var eventID: String             // a `day.yaml` event id
    var at: Date

    init(dayKey: String, eventID: String, at: Date) {
        self.key = DayShapeOverride.key(dayKey: dayKey, eventID: eventID)
        self.dayKey = dayKey
        self.eventID = eventID
        self.at = at
    }

    static func key(dayKey: String, eventID: String) -> String { "\(dayKey)|\(eventID)" }
}

/// What was actually eaten, as opposed to `MealTick`'s "the planned meal happened".
///
/// The two coexist on purpose. Ticking the planned meal is still the common case and costs
/// one tap; this is for the meals that weren't the plan, and it carries the numbers.
///
/// The live macros are the user's truth — every one of them is editable, because the
/// estimate is a first draft. `estimateJSON` holds the model's original answer unchanged
/// beside them, so the pair is the record: three months later a suspicious week can be
/// reconstructed from what was claimed and what it was corrected to. That audit trail
/// outlives the photo by design — the image is a working file and gets swept, the reasoning
/// doesn't.
@Model
final class MealLog {
    @Attribute(.unique) var id: UUID
    var dayKey: String              // yyyy-MM-dd
    var date: Date
    var slot: String                // breakfast | lunch | dinner | snack
    /// The planned meal this stands in for, when it stands in for one.
    var mealID: String
    /// What the user typed — the detail a photo can't show. Grows across re-estimates.
    var note: String

    /// Five flat columns rather than one `Nutrients`, because they are what shipped and
    /// changing a property on a live `@Model` needs a migration this schema can't express
    /// (see `Model/Schema.swift`). `nutrients` below is how everything else reads them, so
    /// the flatness stops here.
    var kcal: Int
    var proteinG: Int
    var carbsG: Int
    var fatG: Int
    var calciumMg: Int

    var confidence: String          // low | medium | high
    var source: String              // ai | manual | repeat
    var modelID: String
    /// True once any number was changed by hand. What makes this row worth feeding back to
    /// the model as an example of this person's portions.
    var edited: Bool

    /// The current item breakdown, and the model's untouched original. Both JSON: they're
    /// read as a whole or not at all, and keeping them as text avoids a relationship
    /// migration the first time the shape changes.
    var itemsJSON: String
    var estimateJSON: String

    /// Vestigial. An earlier build kept the photo on disk and named it here; nothing writes
    /// either field now, because no photo is ever stored — it lives in memory for the length
    /// of one estimate and `MealEstimate.described` is what survives it.
    ///
    /// They stay because dropping a property from a shipped `@Model` needs a migration this
    /// schema can't express (see `Model/Schema.swift`), and two unused strings are cheaper
    /// than that. `LogStore.purgeMealPhotos` sets `photoDeleted` on any row that still names
    /// a file, so an old row reads as "the photo is gone" rather than as a missing file.
    var photoFilename: String
    var photoDeleted: Bool

    /// The slot for something eaten that wasn't the plan — a street snack, a coffee, a
    /// second lunch. It stands in for no planned meal, which is why it never suppresses a
    /// tick and always adds.
    static let adhocSlot = "adhoc"

    /// A meal copied wholesale from one eaten before, without an API call.
    ///
    /// Its own `source`, because neither of the other two is true of it: the numbers came
    /// from a model, but not from a call made for this row, and `modelID` names the model
    /// that answered the *original* — which is the only model that ever saw this plate.
    static let repeatSource = "repeat"

    /// The row's five numbers as the one type everything else speaks.
    var nutrients: Nutrients {
        get {
            Nutrients(
                kcal: kcal, protein: proteinG, carbs: carbsG, fat: fatG, calciumMg: calciumMg
            )
        }
        set {
            kcal = newValue.kcal
            proteinG = newValue.macros.protein
            carbsG = newValue.macros.carbs
            fatG = newValue.macros.fat
            calciumMg = newValue.calciumMg
        }
    }

    // Computed, so none of the three below is a stored property and none of them costs a
    // schema version — see `Model/Schema.swift` for why that distinction is the load-bearing
    // one on a shipped `@Model`.

    /// The model's untouched answer, or nil for a row typed in by hand.
    var storedEstimate: MealEstimate? {
        guard !estimateJSON.isEmpty else { return nil }
        return try? OpenRouterClient.decode(MealEstimate.self, from: estimateJSON)
    }

    /// The current item breakdown — the corrected one where there is a correction.
    var loggedItems: [MealEstimate.Item] {
        guard !itemsJSON.isEmpty else { return [] }
        return (try? OpenRouterClient.decode([MealEstimate.Item].self, from: itemsJSON)) ?? []
    }

    /// Everything written about this meal, for matching it against another one.
    ///
    /// Both halves, not one. The model's `described` sentence says what was on the plate and
    /// the note says what the photo couldn't show, and a repeated dish is as likely to be
    /// recognisable from either.
    var searchText: String {
        [storedEstimate?.described ?? "", note].filter { !$0.isEmpty }.joined(separator: " ")
    }

    init(
        dayKey: String,
        date: Date = .now,
        slot: String,
        mealID: String = "",
        note: String = "",
        kcal: Int = 0,
        proteinG: Int = 0,
        carbsG: Int = 0,
        fatG: Int = 0,
        calciumMg: Int = 0,
        confidence: String = "low",
        source: String = "manual",
        modelID: String = "",
        edited: Bool = false,
        itemsJSON: String = "",
        estimateJSON: String = "",
        photoFilename: String = "",
        photoDeleted: Bool = false
    ) {
        self.id = UUID()
        self.dayKey = dayKey
        self.date = date
        self.slot = slot
        self.mealID = mealID
        self.note = note
        self.kcal = kcal
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.calciumMg = calciumMg
        self.confidence = confidence
        self.source = source
        self.modelID = modelID
        self.edited = edited
        self.itemsJSON = itemsJSON
        self.estimateJSON = estimateJSON
        self.photoFilename = photoFilename
        self.photoDeleted = photoDeleted
    }
}

/// One line of the coach thread.
///
/// Flat and ungrouped: there is one conversation, trimmed to a token budget when it's sent.
/// Persisted so the thread survives the app closing, which is the only reason it's a model
/// rather than view state.
@Model
final class ChatMessage {
    @Attribute(.unique) var id: UUID
    var date: Date
    var fromUser: Bool
    var text: String

    init(fromUser: Bool, text: String, date: Date = .now) {
        self.id = UUID()
        self.date = date
        self.fromUser = fromUser
        self.text = text
    }
}

// Note: which model answered is deliberately *not* stored here. Adding a property to a
// shipped `@Model` needs a new `VersionedSchema`, and SwiftData derives a version's checksum
// from its model definitions — so a version whose type list is unchanged collides with the
// previous one ("Duplicate version checksums detected") and the store won't open. Expressing
// it properly means a per-version copy of every model type, which is a rewrite of this file
// for one string. The coach shows the fallback for the session instead.

/// One night's sleep, keyed by the morning it ends on.
///
/// `sleepAt` is stamped the evening before and `wakeAt` the next morning, so a row is
/// routinely half-filled overnight — that is the normal state, not an error. Everything
/// movable in the day hangs off `wakeAt`.
@Model
final class SleepLog {
    @Attribute(.unique) var dayKey: String      // yyyy-MM-dd of the *wake* day
    var sleepAt: Date?
    var wakeAt: Date?

    init(dayKey: String, sleepAt: Date? = nil, wakeAt: Date? = nil) {
        self.dayKey = dayKey
        self.sleepAt = sleepAt
        self.wakeAt = wakeAt
    }

    /// Hours slept, once both ends are stamped.
    var hours: Double? {
        guard let sleepAt, let wakeAt, wakeAt > sleepAt else { return nil }
        return wakeAt.timeIntervalSince(sleepAt) / 3600
    }
}

/// Whether a reminder fires, and — for the two prompts that aren't placed by the day
/// planner — what o'clock it fires at.
///
/// Everything else in the day is timed from the wake stamp by `DayPlanner`, so for those
/// keys only `enabled` is read.
@Model
final class ReminderPreference {
    @Attribute(.unique) var key: String     // e.g. "supp.morning", "meal.lunch", "session"
    var hour: Int
    var minute: Int
    var enabled: Bool

    init(key: String, hour: Int, minute: Int, enabled: Bool = true) {
        self.key = key
        self.hour = hour
        self.minute = minute
        self.enabled = enabled
    }

    /// The fixed keys, for switches that exist whatever the catalog says.
    ///
    /// Only `prompt.wake` still owns a clock — it's the morning nudge, and it can't be
    /// timed from a wake stamp because it's what produces one. The per-event switches are
    /// seeded from `day.yaml` by `LogStore.seedPreferences`, so the two sides can't drift
    /// into keys that look like toggles but control nothing.
    static let defaults: [String: (Int, Int)] = [
        "prompt.wake": (7, 0),
        "prompt.sleep": (22, 30),
        "session": (7, 0),
        "meal.prep": (20, 30),
    ]

    /// The switch key for one `day.yaml` event. Must match `ReminderScheduler`'s key.
    static func key(for event: DayEvent) -> String? {
        switch event.kind {
        case "supplement": return "supp.\(event.id)"
        case "meal": return "meal.\(event.id)"
        case "routine": return "routine.\(event.id)"
        default: return nil
        }
    }
}
