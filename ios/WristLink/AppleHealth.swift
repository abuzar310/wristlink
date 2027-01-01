import Foundation
import HealthKit
import Observation

/// Copies the watch's readings and workouts into Apple Health.
///
/// That needs Apple's HealthKit permission inside the app's signature. The .ipa asks for it, but some
/// sideloading tools leave it out when they sign, and then Apple Health is closed to the app. The
/// readings still show in the app, and Shortcuts can put them in Apple Health instead.
@Observable
final class AppleHealth: @unchecked Sendable {
    static let shared = AppleHealth()

    enum State: Equatable {
        case off
        case on
        case notInSignature
        case denied
        case failed(String)
    }

    /// Workouts have a permission of their own, and an app that had Apple Health on before it could
    /// copy them hasn't asked for it yet.
    enum Workouts: Equatable {
        case notAsked
        case on
        case denied
    }

    private(set) var state: State
    /// Only means something while `state` is on.
    private(set) var workouts = Workouts.notAsked
    /// Goes up with every workout saved, so a screen that counts the waiting ones knows to count again.
    private(set) var workoutsSaved = 0
    /// Why the last workout couldn't be saved, in Apple Health's words. Nil once one is saved again.
    private(set) var workoutProblem: String?

    private let health = HKHealthStore()
    private var saving = false
    private var askedAgain = false
    private static let key = "appleHealthOn"

    private init() {
        state = UserDefaults.standard.bool(forKey: Self.key) ? .on : .off
        if Signature.allowsHealthKit == false { state = .notInSignature }
        if state == .on { workouts = workoutsAllowed }
    }

    private static let quantities: [Reading.Kind: (HKQuantityType, HKUnit)] = [
        .heartRate: (HKQuantityType(.heartRate), .count().unitDivided(by: .minute())),
        .steps: (HKQuantityType(.stepCount), .count()),
        .distance: (HKQuantityType(.distanceWalkingRunning), .meter()),
        .floors: (HKQuantityType(.flightsClimbed), .count()),
    ]

    private static func sampleType(_ kind: Reading.Kind) -> HKSampleType {
        quantities[kind]?.0 ?? HKCategoryType(.sleepAnalysis)
    }

    @MainActor
    func turnOn() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            state = .failed("Apple Health isn't available on this device.")
            return
        }
        var types = Set(Reading.Kind.allCases.map(Self.sampleType))
        types.insert(HKObjectType.workoutType())
        do {
            try await health.requestAuthorization(toShare: types, read: [])
        } catch {
            state = error.localizedDescription.contains("entitlement") ? .notInSignature : .failed(error.localizedDescription)
            return
        }
        workouts = workoutsAllowed
        guard !allowedKinds.isEmpty || workouts == .on else {
            state = .denied
            return
        }
        UserDefaults.standard.set(true, forKey: Self.key)
        state = .on
        await saveNew()
    }

    @MainActor
    func turnOff() {
        UserDefaults.standard.set(false, forKey: Self.key)
        state = .off
    }

    /// Asks for the workouts alone, when the readings were allowed before workouts could be copied.
    /// This brings up Apple's own sheet, so it is only for a button the user taps.
    @MainActor
    func allowWorkouts() async {
        guard state == .on else { return }
        do {
            try await health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
        } catch {
            // Nothing changed: the button stays, to try again
            return
        }
        workouts = workoutsAllowed
        await saveNew()
    }

    private var allowedKinds: Set<Reading.Kind> {
        Set(Reading.Kind.allCases.filter { health.authorizationStatus(for: Self.sampleType($0)) == .sharingAuthorized })
    }

    private var workoutsAllowed: Workouts {
        switch health.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized: .on
        case .sharingDenied: .denied
        default: .notAsked
        }
    }

    /// Saves whatever Apple Health doesn't have yet. A call that comes while one is running makes it
    /// look once more when it is done.
    @MainActor
    func saveNew() async {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        guard state == .on else { return }
        if saving {
            askedAgain = true
            return
        }
        saving = true
        defer { saving = false }
        repeat {
            askedAgain = false
            await saveReadings()
            await saveWorkouts()
        } while askedAgain
    }

    @MainActor
    private func saveReadings() async {
        let kinds = allowedKinds
        guard !kinds.isEmpty else { return }
        while true {
            let waiting = ReadingStore.shared.notInAppleHealth(kinds: kinds, limit: 500)
            if waiting.isEmpty { return }
            do {
                try await health.save(waiting.map { sample($0.reading) })
                ReadingStore.shared.markInAppleHealth(waiting.map(\.id))
            } catch {
                // They stay marked as new, and are tried again after the next sync
                return
            }
        }
    }

    @MainActor
    private func saveWorkouts() async {
        // The user may have changed it in the Health app since
        let allowed = workoutsAllowed
        if workouts != allowed { workouts = allowed }
        guard allowed == .on else { return }
        for workout in ReadingStore.shared.workoutsNotInAppleHealth() {
            do {
                try await save(workout)
                ReadingStore.shared.markInAppleHealth(workout)
                workoutsSaved += 1
                workoutProblem = nil
            } catch {
                // While the iPhone is locked nothing can be saved, so the rest would fail the same way.
                // Any other failure is that workout's own, and must not hold up the ones after it.
                // Either way it isn't marked, and is tried again after the next sync.
                if (error as? HKError)?.code == .errorDatabaseInaccessible { return }
                workoutProblem = error.localizedDescription
            }
        }
    }

    private var device: HKDevice {
        HKDevice(name: WatchLink.shared.watchName, manufacturer: "Samsung", model: nil, hardwareVersion: nil,
                 firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil)
    }

    private func sample(_ r: Reading) -> HKSample {
        // Saving the same reading twice replaces it instead of counting it twice
        let metadata: [String: Any] = [
            HKMetadataKeySyncIdentifier: "wristlink-\(r.kind.rawValue)-\(r.startMs)-\(r.endMs)",
            HKMetadataKeySyncVersion: 1,
        ]
        if let (type, unit) = Self.quantities[r.kind] {
            return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: r.value),
                                    start: r.start, end: r.end, device: device, metadata: metadata)
        }
        return HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                                start: r.start, end: r.end, device: device, metadata: metadata)
    }

    /// One workout, with its kind and its times. Two things are left out on purpose:
    ///
    /// Its calories, because the watch counts what the body burns at rest into them (Wear OS's
    /// CALORIES_TOTAL), and Apple Health keeps resting and active calories apart.
    ///
    /// Its heart rate, because those readings are in Apple Health already, saved as readings: adding
    /// them to the workout here would save them a second time.
    private func save(_ workout: Workout) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = workout.kind.activity
        if workout.kind.isIndoors { configuration.locationType = .indoor }
        var metadata: [String: Any] = [
            // Should it be saved twice after all, Apple Health keeps one
            HKMetadataKeySyncIdentifier: "wristlink-workout-\(workout.endMs)",
            HKMetadataKeySyncVersion: 1,
        ]
        if workout.kind.isIndoors { metadata[HKMetadataKeyIndoorWorkout] = true }
        let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: device)
        do {
            try await builder.beginCollection(at: workout.start)
            try await builder.addMetadata(metadata)
            try await builder.endCollection(at: workout.end)
            // Gives no workout back while the iPhone is locked, though it is saved: only an error means it isn't
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
    }
}

private extension Workout.Kind {
    var activity: HKWorkoutActivityType {
        switch self {
        case .strength: .traditionalStrengthTraining
        case .treadmill: .running
        case .walk: .walking
        case .bike: .cycling
        case .hiit: .highIntensityIntervalTraining
        case .other: .other
        }
    }

    /// The watch's treadmill and indoor bike. A walk can be either, and the rest Apple Health doesn't ask about.
    var isIndoors: Bool { self == .treadmill || self == .bike }
}

#if DEBUG
extension AppleHealth {
    /// For screenshots in the simulator: turned on earlier, and not yet asked about workouts.
    func pretendOn() {
        state = .on
        workouts = .notAsked
    }
}
#endif

/// What the tool that signed this app put in its signature.
enum Signature {
    private static let profile: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
    }()

    /// Nil when it can't be told, for example in the simulator.
    static var allowsHealthKit: Bool? {
        guard let entitlements = profile?["Entitlements"] as? [String: Any] else { return nil }
        return entitlements["com.apple.developer.healthkit"] as? Bool ?? false
    }

    /// With a free Apple ID, seven days after installing.
    static var expires: Date? { profile?["ExpirationDate"] as? Date }
}
