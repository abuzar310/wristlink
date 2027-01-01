import Foundation

/// A strength workout written down beforehand: what to do, and in which order. It is made here, sent
/// to the watch, and followed there set by set. Mirrors Plan.kt in the watch app.
struct Plan: Codable, Identifiable, Hashable {
    /// One line: so many sets of an exercise, with the reps and the weight to aim for.
    struct Item: Codable, Identifiable, Hashable {
        var id = UUID()
        /// The place in the watch's list of exercises, counted from 1.
        var exercise: Int
        var sets = 3
        var reps = 10
        /// Nil for the body's own weight, or when the plan names none: the watch then starts from the
        /// weight it was last done with.
        var kg: Double?

        var title: String { Exercise.title(exercise) }

        /// "4 × 10, 60 kg" or "3 × 15"
        var text: String {
            let amount = "\(sets) × \(reps)"
            return kg.map { "\(amount), \(Strength.kilograms($0)) kg" } ?? amount
        }
    }

    var id = UUID()
    var name = ""
    var items: [Item] = []

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var title: String { trimmedName.isEmpty ? "Plan" : trimmedName }

    var totalSets: Int { items.reduce(0) { $0 + $1.sets } }

    /// "4 exercises, 14 sets"
    var summary: String {
        if items.isEmpty { return "No exercises yet" }
        return "\(items.count == 1 ? "1 exercise" : "\(items.count) exercises"), \(totalSets == 1 ? "1 set" : "\(totalSets) sets")"
    }
}

extension Plan.Item {
    /// A new line for an exercise: as it was done the last time, or three sets of ten.
    init(exercise: Int, last: Lift.Session?) {
        let best = last?.best
        self.init(exercise: exercise, sets: min(max(last?.sets.count ?? 3, 1), 6), reps: min(max(best?.reps ?? 10, 1), PlanCode.maxReps),
                  kg: best?.kg)
    }
}

extension Plan {
    /// A workout as it was done, to do again: its exercises in their order, each with as many sets,
    /// the reps of its middle set and its heaviest weight. Nil if none of its sets has an exercise.
    init?(repeating workout: Workout, name: String) {
        let items = workout.setsByExercise.compactMap { group -> Item? in
            guard let exercise = group.exercise, !group.sets.isEmpty else { return nil }
            let reps = group.sets.map(\.reps).sorted()[group.sets.count / 2]
            return Item(exercise: exercise, sets: min(group.sets.count, PlanCode.maxSets), reps: min(max(reps, 1), PlanCode.maxReps),
                        kg: group.sets.compactMap(\.kg).max())
        }
        guard !items.isEmpty else { return nil }
        self.init(name: name, items: Array(items.prefix(PlanCode.maxItems)))
    }
}

/// The plans as the watch is sent them (PlanCodec in its Plan.kt). Little endian:
///
///     format u8 (1), plans u8, then for each plan:
///       name length u8, the name in UTF-8, lines u8, then for each line:
///         exercise u8 (the place in Exercise, counted from 1), sets u8, reps u8, kilograms times ten u16
enum PlanCode {
    static let format: UInt8 = 1
    /// What the watch keeps at most, and what fits a line's bytes.
    static let maxPlans = 12, maxItems = 20, maxNameBytes = 40
    static let maxSets = 20, maxReps = 100, maxKg = 500.0

    /// A plan without lines isn't sent: there is nothing to follow.
    static func encode(_ plans: [Plan]) -> [UInt8] {
        let sent = plans.filter { !$0.items.isEmpty }.prefix(maxPlans)
        var bytes = [format, UInt8(sent.count)]
        for plan in sent {
            let name = nameBytes(plan.trimmedName)
            let items = plan.items.prefix(maxItems)
            bytes.append(UInt8(name.count))
            bytes += name
            bytes.append(UInt8(items.count))
            for item in items {
                let tenths = ((item.kg ?? 0) * 10).rounded()
                let kg = tenths.isFinite ? UInt16(min(max(tenths, 0), maxKg * 10)) : 0
                bytes += [UInt8(clamping: item.exercise), UInt8(clamping: item.sets), UInt8(clamping: item.reps), UInt8(kg & 0xFF), UInt8(kg >> 8)]
            }
        }
        return bytes
    }

    /// What the watch says it keeps when it keeps these plans: their checksum, and 0 for none.
    static func crc(_ plans: [Plan]) -> UInt32 {
        let bytes = encode(plans)
        return bytes.count > 2 ? CRC32.of(bytes) : 0
    }

    /// As much of the name as fits, cut between two characters and not inside one.
    private static func nameBytes(_ name: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for character in name {
            let next = Array(String(character).utf8)
            if bytes.count + next.count > maxNameBytes { break }
            bytes += next
        }
        return bytes
    }
}
