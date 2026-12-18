import Foundation
import SwiftData
import SwiftUI

/// The store's schema, versioned.
///
/// Written while there is nothing to migrate, which is the only comfortable time to write
/// it. The logs are the single copy of months of training data — sets, notes, sleep — and
/// a sideloaded build is reinstalled every seven days when the signature expires. The
/// first non-additive change without a plan here would fail to open the store on launch,
/// with the data still inside and no way to reach it.
///
/// Adding a new `@Model` type is lightweight-compatible and needs no stage: bump the
/// version, list it in `models`, and leave `stages` alone. Renaming or retyping a property
/// does need a stage, and `SwiftDataSchema.stages` is where it goes.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    /// `SetLog` as it shipped through V4 — before `loadType` and `bandTension` existed.
    ///
    /// A version's checksum comes from its **model definitions**, so the moment the live
    /// `SetLog` grew two attributes, every version listing it changed checksum too. V4 then
    /// meant one thing on a phone and another in the new binary, and the store on the phone
    /// matched no known version: `loadIssueModelContainer`, data intact and unreachable.
    ///
    /// The fix is this frozen copy. V1 through V4 list it and so keep the checksums they
    /// shipped with; V5 lists the live `SetLog` and the stage between them is the two added
    /// attributes, which is the case inference handles. Only the model that actually changed
    /// needs a copy — the other eleven types are shared by every version, since one differing
    /// type is enough to separate two checksums.
    ///
    /// **Frozen. Never edit this type.** A change here rewrites the checksum of every version
    /// it appears in, which is the bug it exists to prevent.
    @Model
    final class SetLog {
        var sessionID: UUID
        var exerciseID: String
        var exerciseName: String
        var setIndex: Int
        var weight: Double
        var reps: Int
        var date: Date

        init(
            sessionID: UUID, exerciseID: String, exerciseName: String, setIndex: Int,
            weight: Double, reps: Int, date: Date = .now
        ) {
            self.sessionID = sessionID
            self.exerciseID = exerciseID
            self.exerciseName = exerciseName
            self.setIndex = setIndex
            self.weight = weight
            self.reps = reps
            self.date = date
        }
    }

    static var models: [any PersistentModel.Type] {
        [
            SessionLog.self, Self.SetLog.self, ExerciseNote.self,
            SupplementTick.self, MealTick.self, ReminderPreference.self,
            SleepLog.self,
        ]
    }
}

/// V1 plus the two models the AI features write: `MealLog` and `ChatMessage`.
///
/// Nothing from V1 changed shape, so this is the lightweight case the doc above describes —
/// two new types, no stage work, existing rows untouched. `MealTick` deliberately survives
/// alongside `MealLog`: ticking the planned meal is still the common case, and migrating
/// months of ticks into estimates would invent numbers nobody entered.
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        SchemaV1.models + [MealLog.self, ChatMessage.self]
    }
}

/// V2 plus the one-day plan overrides.
///
/// Nothing from V2 changed shape, so this is the lightweight case: one new type, no stage
/// work, existing rows untouched. That is the only kind of schema change this store can
/// take cheaply — changing a property on a shipped model would need a per-version copy of
/// every model type.
enum SchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        SchemaV2.models + [DayShapeOverride.self]
    }
}

/// V3 plus custom and pinned exercises. Nothing from V3 changed shape, so this is the
/// lightweight case: two new types, no stage work, existing rows untouched.
enum SchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    static var models: [any PersistentModel.Type] {
        SchemaV3.models + [CustomExercise.self, PinnedExercise.self]
    }
}

/// V4 with the live `SetLog`, which carries `loadType` and `bandTension`.
///
/// The only difference from V4 is that one type — every version above lists
/// `SchemaV1.SetLog`, the shape that shipped, and this one lists the current class. Two added
/// attributes, one with a default and one optional, is what inferred lightweight migration is
/// for: existing rows fill in `weight` and nil, and every row already stored *was* a weight,
/// so the default is right.
enum SchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            SessionLog.self, SetLog.self, ExerciseNote.self,
            SupplementTick.self, MealTick.self, ReminderPreference.self,
            SleepLog.self, MealLog.self, ChatMessage.self,
            DayShapeOverride.self, CustomExercise.self, PinnedExercise.self,
        ]
    }
}

/// V5 plus the two per-exercise progression models: `ExerciseProgressState` and `PainLog`.
///
/// Nothing from V5 changed shape, so this is the lightweight case the file header describes —
/// two new types, no stage work, existing rows untouched, and no frozen copy of anything. That
/// is the cheap kind of schema change, and it is why the ladder state went into its own models
/// rather than onto `SetLog`: a `painSeverity` column on the shipped `SetLog` would have cost a
/// second frozen copy and a version for every type listing it.
enum SchemaV6: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }

    static var models: [any PersistentModel.Type] {
        SchemaV5.models + [ExerciseProgressState.self, PainLog.self]
    }
}

/// V6 plus `ScaleReading`, the FT-009 body-comp log. A brand-new type, so this is the
/// lightweight case: no stage, nothing else changes shape.
enum SchemaV7: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }

    static var models: [any PersistentModel.Type] {
        SchemaV6.models + [ScaleReading.self]
    }
}

/// One morning's bioimpedance scale reading. `weightLb`/`bodyFatPct` are the two fields the
/// scale's own "Manual Input" screen requires; the rest mirror its other ten fields and are
/// optional so a hand-typed entry isn't blocked on data the person doesn't have in front of
/// them.
///
/// `bmrKcal` is stored for reference only — `EnergyTarget` never reads it. The scale's BMR
/// is a regression off its own (inflated) lean-mass estimate; the measured lab RMR in
/// `metrics.yaml` is what drives energy targets.
@Model
final class ScaleReading {
    var date: Date
    var weightLb: Double
    var bodyFatPct: Double
    var bmiPct: Double?
    var fatFreeWeightLb: Double?
    var subcutaneousFatPct: Double?
    var visceralFat: Int?
    var bodyWaterPct: Double?
    var skeletalMusclePct: Double?
    var boneMassLb: Double?
    var bmrKcal: Int?
    var muscleMassLb: Double?
    var proteinPct: Double?
    var metabolicAge: Int?
    /// "manual" | "health" — which entry path wrote this row.
    var source: String

    init(
        date: Date, weightLb: Double, bodyFatPct: Double, source: String,
        bmiPct: Double? = nil, fatFreeWeightLb: Double? = nil,
        subcutaneousFatPct: Double? = nil, visceralFat: Int? = nil,
        bodyWaterPct: Double? = nil, skeletalMusclePct: Double? = nil,
        boneMassLb: Double? = nil, bmrKcal: Int? = nil, muscleMassLb: Double? = nil,
        proteinPct: Double? = nil, metabolicAge: Int? = nil
    ) {
        self.date = date
        self.weightLb = weightLb
        self.bodyFatPct = bodyFatPct
        self.source = source
        self.bmiPct = bmiPct
        self.fatFreeWeightLb = fatFreeWeightLb
        self.subcutaneousFatPct = subcutaneousFatPct
        self.visceralFat = visceralFat
        self.bodyWaterPct = bodyWaterPct
        self.skeletalMusclePct = skeletalMusclePct
        self.boneMassLb = boneMassLb
        self.bmrKcal = bmrKcal
        self.muscleMassLb = muscleMassLb
        self.proteinPct = proteinPct
        self.metabolicAge = metabolicAge
    }
}

enum SwiftDataSchema: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            SchemaV1.self, SchemaV2.self, SchemaV3.self,
            SchemaV4.self, SchemaV5.self, SchemaV6.self, SchemaV7.self,
        ]
    }

    /// Adding a `@Model` is lightweight-compatible, so V1 → V2 needs no rewriting. A change
    /// that renames or retypes a property does, and `.custom(...)` is where it would go.
    ///
    /// A version whose *model list* is unchanged from the one before it cannot be added at
    /// all: SwiftData derives each version's checksum from its model definitions, so an
    /// identical list throws "Duplicate version checksums detected" and the store won't
    /// open. Changing a property on an existing model therefore means giving that version
    /// its own copy of every model type — a much bigger change than it sounds, and worth
    /// weighing against dropping the property.
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
            .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
            .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self),
            .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self),
            .lightweight(fromVersion: SchemaV5.self, toVersion: SchemaV6.self),
            .lightweight(fromVersion: SchemaV6.self, toVersion: SchemaV7.self),
        ]
    }
}

/// The schema the app actually opens. Named so the two call sites below can't drift apart
/// the next time a version is added.
///
/// **`SetLog` gained `loadType` and `bandTension` without a new version once, and the phone
/// wouldn't open its store.** The reasoning was that a V5 whose model list is identical to
/// V4's throws "Duplicate version checksums detected", so the additive change should ride on
/// V4 — but "identical model list" was the wrong reading. A version's checksum is derived
/// from its model *definitions*, so growing `SetLog` silently rewrote V4's checksum too. The
/// stored file was written by the old V4 and the binary asked for the new one; nothing matched
/// it, no stage applied, and the container failed with `loadIssueModelContainer` — months of
/// logs intact on disk and unreachable.
///
/// V5 is the fix, and it costs one frozen type rather than the eleven the old note feared:
/// `SchemaV1.SetLog` holds the shipped shape so V1–V4 keep their original checksums, V5 lists
/// the live class, and one differing type is enough to separate two checksums. The stage is
/// lightweight because two added attributes is what inference handles.
///
/// The rule that survives: **any property added to a shipped `@Model` needs a new version and
/// a frozen copy of that model in the versions below it.** Only a brand-new type is free.
///
/// What no test here proves is the transition from a store written by the previous build —
/// that needs the old binary, which the suite doesn't have. The mitigation is why
/// `ModelContainer.app()` returns a `Result`: if the store refuses to open, the app says so
/// and falls back to memory rather than trapping, and the file is still there to export from.
/// That is exactly what it did, which is how this was caught with the data still intact.
typealias CurrentSchema = SchemaV7

/// Set when the app is running on a throwaway in-memory store because the real one
/// wouldn't open. Views read it to say so out loud.
extension EnvironmentValues {
    @Entry var storeFailure: String?
}

extension ModelContainer {

    /// The app's store, or a description of why it couldn't be opened.
    ///
    /// Returns the error rather than trapping: a failure here means the file exists but
    /// can't be read with this schema, and crashing on launch is the one response that
    /// gives no route to the export.
    static func app() -> Result<ModelContainer, Error> {
        do {
            return .success(try ModelContainer(
                for: Schema(versionedSchema: CurrentSchema.self),
                migrationPlan: SwiftDataSchema.self
            ))
        } catch {
            return .failure(error)
        }
    }

    /// An empty in-memory store, so a schema failure still opens to a usable app that can
    /// explain itself. Nothing written to it survives.
    static func inMemory() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}
