import Foundation

/// A supplement taken as a course: a run of doses that steps down and then ends.
///
/// Counted in doses taken, never in dates. The course starts on the first tick, so it can be
/// authored before the bottle arrives; a week away pauses it instead of spending it; and once
/// the last step's doses are in, it is never due again.
///
/// Pure, like `WeeklyQuota`, which it feeds: this picks the week's target, that spreads it.
enum SupplementCourse {

    /// Doses per week the course asks for on `date`, or nil once it has finished.
    ///
    /// Only days *before* `date` count, so ticking today's dose can't move today's own step
    /// out from under the row it was ticked on.
    static func perWeek(_ course: [CourseStep], on date: Date, takenDays: Set<String>) -> Int? {
        let today = PlanDates.isoDay.string(from: date)
        var taken = takenDays.filter { $0 < today }.count
        for step in course {
            if taken < step.doses { return step.perWeek }
            taken -= step.doses
        }
        return nil
    }
}
