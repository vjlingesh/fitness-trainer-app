import Foundation
import HealthKit

/// The real health store.
///
/// Kept thin on purpose. Everything that could be got wrong — whether a reading may be
/// written, and what happens when it disagrees with what the person said — lives in
/// `SleepImport`, which is testable. This file is the part that cannot be: HealthKit does
/// not exist in a unit test process, and a device is the only place its behaviour is real.
///
/// The capability signs under this project's free Apple ID. That was the gate on the whole
/// feature and it was verified by building to the device with the entitlement and reading it
/// back out of the signed binary — the issued profile grants `com.apple.developer.healthkit`
/// along with `.access` and `.background-delivery`. It expires with the seven-day sideload
/// like everything else here.
struct HealthKitReader: HealthReader {
    private let store = HKHealthStore()

    /// Sleep only, for now. Steps, weight and heart-rate variability each earn their own
    /// entry here when something actually reads them — a permission asked for and never
    /// used is a dialog that costs trust and buys nothing.
    private var readTypes: Set<HKObjectType> {
        Set([HKObjectType.categoryType(forIdentifier: .sleepAnalysis)].compactMap { $0 })
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestReadAccess() async {
        guard isAvailable else { return }
        // The completion's `Bool` says the ask completed, not that anything was granted —
        // HealthKit never reports the latter — so it is deliberately dropped here rather
        // than passed up as a value somebody would read as permission.
        await withCheckedContinuation { continuation in
            store.requestAuthorization(toShare: [], read: readTypes) { _, _ in
                continuation.resume()
            }
        }
    }

    func wakeTime(endingOn day: Date) async -> Date? {
        guard isAvailable, let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return nil
        }

        // A night that ends this morning starts yesterday, so the window opens at noon the
        // day before: early enough for any bedtime, late enough not to sweep in the
        // previous night's samples.
        let calendar = Calendar.current
        let morning = calendar.startOfDay(for: day)
        guard let noonBefore = calendar.date(byAdding: .hour, value: -12, to: morning) else {
            return nil
        }
        let window = HKQuery.predicateForSamples(
            withStart: noonBefore, end: calendar.date(byAdding: .day, value: 1, to: morning)
        )

        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: window,
                limit: HKObjectQueryNoLimit,
                // Unsorted: the answer is `.max()` of a filtered subset, so paying HealthKit
                // to order the whole result would be the redundant half of the two — and the
                // half that stops being correct if the filter below ever changes.
                sortDescriptors: nil
            ) { _, found, _ in
                continuation.resume(returning: (found as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }

        // Asleep, not "in bed": a phone on a nightstand records the second and a ring
        // records the first, and the question is when the night finished. The last such
        // stretch to end is the morning — a ring logs brief wakes all night, and the first
        // of those is not when anybody got up.
        return samples
            .filter { asleepValues.contains($0.value) }
            .map(\.endDate)
            .max()
    }

    private var asleepValues: Set<Int> {
        Set(
            [
                HKCategoryValueSleepAnalysis.asleepUnspecified,
                .asleepCore,
                .asleepDeep,
                .asleepREM,
            ].map(\.rawValue)
        )
    }
}
