import SwiftUI

/// One pending rung change, offered rather than applied.
///
/// Both directions are a question, and that is deliberate in both. `monthly.yaml`'s own
/// checklist warns that advancing early costs a re-injury, and a wrong "you're getting worse"
/// is demoralising enough to be its own harm. Declining leaves the state untouched and the
/// verdict simply re-appears next time it re-qualifies — it does not nag every session.
///
/// Mirrors `ProgressionPromptCard` in the Android app's `ui/workout/ProgressionPrompt.kt`.
struct ProgressionPromptCard: View {
    let exercise: Exercise
    /// The rung the verdict moves to. Nil only if the catalog is malformed, in which case the
    /// card names the anchor rather than showing nothing.
    let nextRung: Exercise?
    let verdict: ExerciseProgression.Verdict
    let onAccept: () -> Void
    let onDismiss: () -> Void

    private var advancing: Bool { verdict.action == .advance }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                RuledHeader(title: advancing ? "Ready to progress" : "Ease off")

                Text(headline)
                    .font(Theme.text(.body, weight: .semibold))
                    .foregroundStyle(Theme.ink)

                Text(verdict.reason)
                    .font(Theme.text(.detail))
                    .foregroundStyle(Theme.inkMuted)

                HStack(spacing: Theme.Space.sm) {
                    InstrumentButton(
                        title: advancing ? "Not yet" : "Keep going",
                        filled: false,
                        action: onDismiss
                    )
                    InstrumentButton(
                        title: advancing ? "Move up" : "Step back",
                        action: onAccept
                    )
                }
            }
        }
    }

    private var headline: String {
        guard let nextRung else { return exercise.name }
        return advancing ? "Move up to \(nextRung.name)?" : "Drop back to \(nextRung.name)?"
    }
}

/// How did that feel? Asked only when something already looked wrong — a set under its rung's
/// target.
///
/// Three answers rather than a slider, because the pattern thresholds are three-valued and a
/// number would imply a precision the decision doesn't use. Dismissing writes nothing: an
/// absent row means the user was never asked, which `ExerciseProgression` must not read as "it was
/// fine".
///
/// Mirrors `PainPromptCard` in the Android app.
struct PainPromptCard: View {
    let exercise: Exercise
    let onAnswer: (String) -> Void

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                RuledHeader(title: "How did that feel?")

                Text(exercise.name)
                    .font(Theme.text(.body, weight: .semibold))
                    .foregroundStyle(Theme.ink)

                HStack(spacing: Theme.Space.sm) {
                    InstrumentButton(title: "Fine", filled: false) { onAnswer(PainLog.none) }
                    InstrumentButton(title: "Mild", filled: false) { onAnswer(PainLog.mild) }
                    InstrumentButton(title: "Sharp", filled: false) { onAnswer(PainLog.sharp) }
                }
            }
        }
    }
}
