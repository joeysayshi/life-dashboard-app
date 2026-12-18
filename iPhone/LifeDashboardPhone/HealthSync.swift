import SwiftUI
import HealthKit

/// Reads steps and sleep from Apple Health on this iPhone and sends them to the Mac, where
/// steps land in Metrics and sleep fills in each day's check-in. Nothing else is read, and
/// nothing is ever written to Health.
@MainActor
final class HealthSync: ObservableObject {
    static let shared = HealthSync()

    @Published private(set) var isSyncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var summary = ""
    @Published private(set) var problem: String?
    @Published private(set) var isOn: Bool

    private let store = HKHealthStore()
    private let defaults = UserDefaults.standard

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    private init() {
        isOn = UserDefaults.standard.bool(forKey: "healthOn")
        let stamp = UserDefaults.standard.double(forKey: "healthLastSync")
        lastSync = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        summary = UserDefaults.standard.string(forKey: "healthSummary") ?? ""
    }

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) { types.insert(steps) }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        return types
    }

    /// Asks for permission to read steps and sleep, then sends what's there.
    func turnOn() async {
        problem = nil
        guard isAvailable else {
            problem = "Health isn't available on this device."
            return
        }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
        } catch {
            problem = "Couldn't ask for Health access: \(error.localizedDescription)"
            return
        }
        isOn = true
        defaults.set(true, forKey: "healthOn")
        await sync(full: true)
    }

    func turnOff() {
        isOn = false
        defaults.set(false, forKey: "healthOn")
    }

    /// Called when the app comes to the front; does nothing if it synced recently.
    func syncIfDue() async {
        guard isOn, !isSyncing else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < 15 * 60 { return }
        await sync(full: lastSync == nil)
    }

    /// Reads the last 14 days (or 400 the first time) and sends them to the Mac.
    func sync(full: Bool) async {
        guard isOn, isAvailable, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        problem = nil
        let calendar = Calendar.current
        let days = full ? 400 : 14
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date())) else { return }

        do {
            let steps = try await dailySteps(from: start, calendar: calendar)
            let spans = try await sleepSpans(from: start)
            let sleep = SleepMath.hoursByNight(spans, calendar: calendar)

            if steps.isEmpty && sleep.isEmpty {
                problem = "Health had no steps or sleep to share. If access was declined, switch it on in Settings, Health, Data Access & Devices, Life Dashboard."
                return
            }
            var stepFields: [String: JSONValue] = [:]
            for (day, count) in steps { stepFields[day] = .number(count) }
            var sleepFields: [String: JSONValue] = [:]
            for (day, hours) in sleep { sleepFields[day] = .number(hours) }

            let ack: HealthAckDTO = try await LinkClient.shared.call(
                "health.push", ["steps": .object(stepFields), "sleep": .object(sleepFields)], timeout: 30)
            let now = Date()
            lastSync = now
            summary = "Sent \(ack.steps) days of steps and \(ack.sleep) nights of sleep."
            defaults.set(now.timeIntervalSince1970, forKey: "healthLastSync")
            defaults.set(summary, forKey: "healthSummary")
        } catch LinkFailure.alreadyDone {
            lastSync = Date()
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Reading Health

    /// Steps per day. HealthKit removes the overlap between a phone and a watch itself.
    private func dailySteps(from start: Date, calendar: Calendar) async throws -> [String: Double] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return [:] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate)
        let anchor = calendar.startOfDay(for: start)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                    options: .cumulativeSum, anchorDate: anchor,
                                                    intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    // "No data" is an empty answer, not a failure.
                    if (error as? HKError)?.code == .errorNoData {
                        continuation.resume(returning: [:])
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                var totals: [String: Double] = [:]
                collection?.enumerateStatistics(from: start, to: Date()) { statistics, _ in
                    guard let sum = statistics.sumQuantity() else { return }
                    let count = sum.doubleValue(for: .count())
                    if count > 0 {
                        totals[LinkDay.key(statistics.startDate, calendar: calendar)] = count.rounded()
                    }
                }
                continuation.resume(returning: totals)
            }
            store.execute(query)
        }
    }

    /// Every stretch of time recorded as asleep (any stage), from any source.
    private func sleepSpans(from start: Date) async throws -> [SleepMath.Span] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        // A night that began just before `start` still counts.
        let predicate = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-12 * 3600), end: nil, options: [])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map { $0.rawValue })
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, samples, error in
                if let error {
                    if (error as? HKError)?.code == .errorNoData {
                        continuation.resume(returning: [])
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                let spans = (samples ?? []).compactMap { sample -> SleepMath.Span? in
                    guard let category = sample as? HKCategorySample, asleep.contains(category.value) else { return nil }
                    return SleepMath.Span(start: category.startDate, end: category.endDate)
                }
                continuation.resume(returning: spans)
            }
            store.execute(query)
        }
    }
}
