import SwiftUI

/// Where today's session is actually being done, which decides whether a screen shows an
/// exercise's `gym:` or its `home:` instructions.
///
/// The plan already carries an answer — `Phase.gymOpen` — but that answers a different
/// question. It says whether a gym is *available* in this phase, which was written for a
/// membership that started on a known date. It cannot know that the gym is available and
/// the user stayed home, which is the ordinary case rather than the exception.
///
/// So this is an override with `auto` as the default: nothing changes for anyone who never
/// touches the control, and the phase keeps deciding until someone says otherwise.
///
/// Deliberately `@AppStorage` rather than a SwiftData model. It is a UI preference, not a
/// record — nothing here belongs in a log export, and adding a `@Model` for it would cost a
/// schema version for a single enum. See the note in `CLAUDE.md` about version checksums:
/// a new `VersionedSchema` whose type list is unchanged collides with the previous one.
enum TrainingLocation: String, CaseIterable, Identifiable {
    /// Follow the phase, which is what the app did before this control existed.
    case auto
    case gym
    case home

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: "Auto"
        case .gym: "Gym"
        case .home: "Home"
        }
    }

    var systemImage: String {
        switch self {
        case .auto: "wand.and.stars"
        case .gym: "dumbbell"
        case .home: "house"
        }
    }

    /// The single seam. Every caller that used to read `plan.phase(on:).gymOpen` passes it
    /// through here instead, so gym and home can never disagree between two screens.
    func gymOpen(phase phaseGymOpen: Bool) -> Bool {
        switch self {
        case .auto: phaseGymOpen
        case .gym: true
        case .home: false
        }
    }

    /// What the screen says under the title, so the reason a home variant is showing is
    /// never a mystery.
    func caption(phase phaseGymOpen: Bool) -> String {
        switch self {
        case .auto: phaseGymOpen ? "Gym variants (from the phase)" : "Home variants (from the phase)"
        case .gym: "Gym variants"
        case .home: "Home variants"
        }
    }

    static let storageKey = "trainingLocation"
}
