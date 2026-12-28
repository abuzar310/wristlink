import Foundation
import HealthKit
import Observation

/// Copies the watch's readings into Apple Health.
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

    private(set) var state: State

    private let health = HKHealthStore()
    private var saving = false
    private static let key = "appleHealthOn"

    private init() {
        state = UserDefaults.standard.bool(forKey: Self.key) ? .on : .off
        if Signature.allowsHealthKit == false { state = .notInSignature }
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
        do {
            try await health.requestAuthorization(toShare: Set(Reading.Kind.allCases.map(Self.sampleType)), read: [])
        } catch {
            state = error.localizedDescription.contains("entitlement") ? .notInSignature : .failed(error.localizedDescription)
            return
        }
        guard !allowedKinds.isEmpty else {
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

    private var allowedKinds: Set<Reading.Kind> {
        Set(Reading.Kind.allCases.filter { health.authorizationStatus(for: Self.sampleType($0)) == .sharingAuthorized })
    }

    /// Saves whatever Apple Health doesn't have yet.
    @MainActor
    func saveNew() async {
        guard state == .on, !saving else { return }
        saving = true
        defer { saving = false }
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

    private func sample(_ r: Reading) -> HKSample {
        // Saving the same reading twice replaces it instead of counting it twice
        let metadata: [String: Any] = [
            HKMetadataKeySyncIdentifier: "wristlink-\(r.kind.rawValue)-\(r.startMs)-\(r.endMs)",
            HKMetadataKeySyncVersion: 1,
        ]
        let device = HKDevice(name: WatchLink.shared.watchName, manufacturer: "Samsung", model: nil, hardwareVersion: nil,
                              firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil)
        if let (type, unit) = Self.quantities[r.kind] {
            return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: r.value),
                                    start: r.start, end: r.end, device: device, metadata: metadata)
        }
        return HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                                start: r.start, end: r.end, device: device, metadata: metadata)
    }
}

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
