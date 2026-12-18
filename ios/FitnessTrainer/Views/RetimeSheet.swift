import SwiftData
import SwiftUI

/// Change when something on the timeline happens.
///
/// One sheet, two writes, and it says which it is making. A past time corrects a fact — the
/// reason this exists is forgetting to tick a box. A future time moves today's plan and
/// marks nothing done. Keeping them visibly separate is the whole design: a ticked box
/// claiming a time it hasn't reached is a false record, and the coach reads these as fact.
///
/// `RetimeTarget` carries no `SwiftData` reference, so a correction is made through
/// `onCorrect` rather than by this sheet re-deriving which tick or log the row was built
/// from — `TodayView` already did that lookup once to compute `target.done`, and repeating
/// it here would be a second place to get a supplement group or a routine's title wrong.
/// The plan-move write needs no such lookup — `LogStore.setOverride`/`clearOverride` only
/// need the event id and a day — so this sheet performs those two directly.
struct RetimeSheet: View {
    let target: RetimeTarget
    /// Correct when `target` actually happened. Returns `false`, and writes nothing, when
    /// the pick is refused — a future time, most likely, since the picker can't leave today.
    let onCorrect: (Date) -> Bool

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date
    @State private var refusal: String?

    init(target: RetimeTarget, onCorrect: @escaping (Date) -> Bool) {
        self.target = target
        self.onCorrect = onCorrect
        _picked = State(initialValue: target.at)
    }

    /// A studio booking runs on the studio's clock, so the plan-move is not offered. Nor is
    /// a row with no override key to write it under.
    static func canMovePlan(pinned: Bool, done: Bool, overrideID: String?) -> Bool {
        !pinned && !done && overrideID != nil
    }

    /// Nothing to correct until it happened.
    static func canCorrectFact(done: Bool) -> Bool { done }

    private var canMove: Bool {
        Self.canMovePlan(pinned: target.pinned, done: target.done, overrideID: target.overrideID)
    }
    private var canCorrect: Bool { Self.canCorrectFact(done: target.done) }

    /// The day the row falls on. The picker only ever moves the clock, never the calendar
    /// day, so this stays `target.at`'s day for the life of the sheet.
    private var dayKey: String { PlanDates.isoDay.string(from: target.at) }

    var body: some View {
        Screen(title: target.title, subtitle: subtitle) {
            if canCorrect || canMove {
                DatePicker("", selection: $picked, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()

                if let refusal {
                    Text(refusal)
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Said before the tap, not discovered after it: one override key covers every
                // floating slot, so a day with two of them moves both.
                if canMove, movesEveryFloatingSlot {
                    Text("Moves every unbooked session today — they're placed as a group.")
                        .font(Theme.text(.detail))
                        .foregroundStyle(Theme.inkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                InstrumentButton(title: actionTitle, systemImage: "clock") { commit() }

                // Gated on `!target.pinned` alone, not `canMove` — a pinned studio booking
                // can never have an override to restore from, but a since-ticked row can:
                // move dinner, eat it, tick it, and `canMove` (which also requires `!done`)
                // would hide the only way left to undo the move. Clearing a day that was
                // never overridden is a harmless no-op, so this doesn't need to know
                // whether one exists.
                if !target.pinned {
                    InstrumentButton(
                        title: "Restore planned time", systemImage: "arrow.uturn.backward",
                        filled: false
                    ) {
                        guard let overrideID = target.overrideID else { return }
                        LogStore.clearOverride(dayKey: dayKey, eventID: overrideID, in: context)
                        dismiss()
                    }
                }
            } else {
                Text(unavailableReason)
                    .font(Theme.text(.body))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Why neither write is on offer, told apart rather than lumped together.
    ///
    /// Two different rows land here and they are not the same thing. A studio booking runs on
    /// someone else's clock. A row with no override key — a monthly recovery item, which the
    /// planner places at wake+4h and never looks up in `overrides` — simply has nowhere to
    /// write a move to; calling that "booked with the studio" told the user a massage was a
    /// class. The distinction reads as pedantic until the sheet says something false.
    static func unavailableReason(for target: RetimeTarget) -> String {
        if target.pinned {
            return "This is a booked class, so it runs on the studio's clock rather than "
                + "this one. Tick it once it's happened and the time can be corrected."
        }
        return "This one can't be moved — the plan places it relative to when you wake rather "
            + "than at a set time. Tick it once it's happened and the time can be corrected."
    }

    private var unavailableReason: String { Self.unavailableReason(for: target) }

    private var subtitle: String {
        if canCorrect { return "Correct when this happened" }
        if canMove { return movesEveryFloatingSlot ? "Move today's sessions" : "Move today's plan" }
        return target.pinned ? "Booked with the studio" : "Can't be moved"
    }

    /// A floating slot shares `day.yaml`'s one `session` event, so an override moves every
    /// floating slot on the day rather than just this row. The planner already treats them as
    /// one group — it spaces them off a single placement — so this is coherent, but the sheet
    /// has to say so or the second session moving looks like a bug.
    static func movesEveryFloatingSlot(_ target: RetimeTarget) -> Bool {
        target.overrideID == "home_session"
    }

    private var movesEveryFloatingSlot: Bool { Self.movesEveryFloatingSlot(target) }

    private var actionTitle: String { canCorrect ? "Correct" : "Move" }

    private func commit() {
        if canCorrect {
            // Distinguish the two ways `LogStore.isCorrectable` refuses a pick — future, or
            // off the day this happened — rather than reporting the future-only message for
            // both. A cross-day pick only became reachable once "Correct" started seeding
            // the wheel from the actual record instead of the plan's placed time.
            if picked > Date() {
                refusal = "That hasn't happened yet — a correction can't be in the future."
                return
            }
            if !Calendar.current.isDate(picked, inSameDayAs: target.at) {
                refusal = "That's a different day than this happened — pick a time on the same day."
                return
            }
            guard onCorrect(picked) else {
                refusal = "That hasn't happened yet — a correction can't be in the future."
                return
            }
        } else if canMove, let overrideID = target.overrideID {
            LogStore.setOverride(dayKey: dayKey, eventID: overrideID, at: picked, in: context)
        }
        dismiss()
    }
}

/// Which row is being retimed, and which writes are legal for it.
///
/// Carries plain values rather than the `PlannedEvent` so the sheet needs no knowledge of
/// the planner, and `Identifiable` so `.sheet(item:)` drives it the way the other sheets
/// on this screen are driven.
struct RetimeTarget: Identifiable, Hashable {
    /// The `PlannedEvent` id, and the sheet's identity. Not always a `day.yaml` event id —
    /// see `overrideID`.
    let id: String
    let title: String
    /// Where the row currently sits, and what the picker opens on.
    let at: Date
    /// A studio booking: the plan-move is refused.
    let pinned: Bool
    /// Already ticked, so a past time corrects a fact.
    let done: Bool
    /// The `day.yaml` event id an override write/clear must use, or `nil` when no plan-move
    /// is possible for this row. `DayPlanner` only ever reads `overrides[event.id]` for a
    /// real `day.yaml` id — `session.*` (a floating slot) and `monthly.*` (a recovery item
    /// placed at wake+4h, which never consults `overrides` at all) are not that, so writing
    /// under either key would silently do nothing. A floating slot has no event id of its
    /// own; it shares `day.yaml`'s single `session`-kind event (`home_session`), so moving
    /// one moves every floating slot for the day — coherent with how `DayPlanner` already
    /// spaces multiple floating slots off that one placement.
    let overrideID: String?
}
