import Foundation

/// Whether the app reads sleep out of Apple Health.
///
/// One `@AppStorage` key rather than a `@Model`, for the same reason as `TimeBoxPreference`
/// and `TrainingLocation`: a new SwiftData entity for one boolean costs a schema version,
/// and the note in `CLAUDE.md` about version checksums applies to every one of them.
///
/// Off until asked for, and that is the permission design. HealthKit's dialog on first launch
/// — before anything has explained what the app would do with a night's sleep — is how a
/// person refuses a feature they would otherwise have wanted. The switch in More is the ask;
/// turning it on is what triggers the system one.
enum HealthPreference {
    static let sleepImportKey = "health.sleepImport"
}
