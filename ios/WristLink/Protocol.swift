import Foundation

/// How the app fetches readings from the watch. Mirrors HealthLinkProtocol.kt in the watch app,
/// which describes the messages. Everything is little endian.
enum LinkProtocol {
    static let service = "521b7443-b550-4dd7-849e-a08623dd0301"
    static let control = "521b7443-b550-4dd7-849e-a08623dd0302"
    static let data = "521b7443-b550-4dd7-849e-a08623dd0303"

    /// The highest record type this app knows. The watch keeps newer ones until an app asks that does,
    /// so a new type needs a number above every one used so far, not one of those left out in between.
    static let highestType = DayTotal.Kind.load.rawValue

    static func pull(maxFrame: Int) -> Data {
        let size = UInt16(clamping: min(maxFrame, 512))
        return Data([0x01, UInt8(size & 0xFF), UInt8(size >> 8), highestType])
    }

    /// The recovery for a day, counted from 1970, for the watch to show.
    static func score(percent: Int, day: Int) -> Data {
        let d = UInt32(clamping: day)
        return Data([0x03, UInt8(clamping: percent)] + (0..<4).map { UInt8(truncatingIfNeeded: d >> (8 * UInt32($0))) })
    }

    static func ack(batch: UInt8, count: Int) -> Data {
        let n = UInt16(clamping: count)
        return Data([0x02, batch, UInt8(n & 0xFF), UInt8(n >> 8)])
    }

    /// Asks the watch for the workout as it goes, for so many seconds: it answers at once, and again
    /// whenever the workout changes. Asked again before they are over, and with 0 to stop. A watch app
    /// from before this doesn't answer.
    static func live(seconds: Int) -> Data { Data([0x06, UInt8(clamping: seconds)]) }

    /// The writes that carry the plans' bytes (PlanCode makes those) to the watch: pieces that each fit
    /// one write, then the end with their length and checksum. The watch answers the end by saying
    /// which plans it keeps now.
    static func plans(_ bytes: [UInt8], transfer: UInt8, maxWrite: Int) -> [Data] {
        let step = max(1, min(maxWrite, 182) - 2)
        var writes = stride(from: 0, to: bytes.count, by: step).map { at -> Data in
            var piece: [UInt8] = [0x04, transfer]
            piece += bytes[at..<min(at + step, bytes.count)]
            return Data(piece)
        }
        let n = UInt16(clamping: bytes.count)
        let crc = CRC32.of(bytes)
        var end: [UInt8] = [0x05, transfer, UInt8(n & 0xFF), UInt8(n >> 8)]
        end += (0..<4).map { UInt8(truncatingIfNeeded: crc >> (8 * UInt32($0))) }
        writes.append(Data(end))
        return writes
    }
}

struct Reading: Equatable {
    enum Kind: UInt8, CaseIterable {
        case heartRate = 1, steps, distance, floors, sleep
    }

    var kind: Kind
    var startMs: Int64
    var endMs: Int64
    var value: Double

    var start: Date { Date(timeIntervalSince1970: Double(startMs) / 1000) }
    var end: Date { Date(timeIntervalSince1970: Double(endMs) / 1000) }
}

/// One record as the watch sends it: a reading, or a part of a workout.
struct Record {
    /// Bytes on the wire: type u8, start and end i64 in milliseconds, value f32.
    static let size = 21

    let type: UInt8
    let startMs, endMs: Int64
    let value: Double

    /// Nil for a record that makes no sense.
    init?(bytes b: ArraySlice<UInt8>) {
        guard b.count == Record.size else { return nil }
        func little(_ offset: Int, _ count: Int) -> UInt64 {
            (0..<count).reduce(0) { $0 | UInt64(b[b.startIndex + offset + $1]) << (8 * UInt64($1)) }
        }
        let start = Int64(bitPattern: little(1, 8))
        let end = Int64(bitPattern: little(9, 8))
        let value = Double(Float(bitPattern: UInt32(little(17, 4))))
        guard end >= start, start > 0, value.isFinite, value > 0 else { return nil }
        type = b[b.startIndex]
        startMs = start
        endMs = end
        self.value = value
    }
}

extension Reading {
    /// Nil for another kind of record.
    init?(_ r: Record) {
        guard let kind = Kind(rawValue: r.type) else { return nil }
        self.init(kind: kind, startMs: r.startMs, endMs: r.endMs, value: r.value)
    }
}

/// A day's total so far. The watch sends it again as it grows, and the newest one for a day counts.
struct DayTotal: Equatable {
    enum Kind: UInt8 {
        /// As the watch counts them, which includes what the body burns at rest. Not for Apple Health.
        case calories = 51
        /// What the heart did outside workouts, as a load like a workout's (DayLoad in the watch app).
        /// With the loads of the day's workouts it makes the day's effort. A watch app from before
        /// this never sends it, and a day the heart rate stayed low all through has none.
        case load = 52
    }

    var kind: Kind
    /// The day's midnight on the watch.
    var dayMs: Int64
    /// When the watch counted it.
    var atMs: Int64
    var value: Double

    var day: Date { Date(timeIntervalSince1970: Double(dayMs) / 1000) }
}

extension DayTotal {
    /// Nil for another kind of record.
    init?(_ r: Record) {
        guard let kind = Kind(rawValue: r.type) else { return nil }
        self.init(kind: kind, dayMs: r.startMs, atMs: r.endMs, value: r.value)
    }
}

/// Puts the watch's notifications back together into whole, checked batches.
struct FrameAssembler {
    enum Event: Equatable {
        /// `count` is what the watch sent, which is what it wants acknowledged.
        case batch(id: UInt8, count: Int, readings: [Reading], parts: [WorkoutPart], totals: [DayTotal])
        case empty
        case hint
        /// Something went missing: ask again.
        case damaged
        /// The checksum of the plans the watch keeps, 0 for none. Only a watch app that takes plans says it.
        case plans(UInt32)
        /// The workout on the watch right now, nil for none. Only said while the app asks for it.
        case live(LiveWorkout?)
    }

    private var batch: UInt8?
    private var bytes: [UInt8] = []

    mutating func reset() {
        batch = nil
        bytes = []
    }

    mutating func add(_ frame: Data) -> Event? {
        let f = [UInt8](frame)
        guard f.count >= 2 else { return nil }
        switch f[0] {
        case 0x10:
            if batch != f[1] {
                batch = f[1]
                bytes = []
            }
            bytes += f[2...]
            return nil
        case 0x11:
            defer { reset() }
            guard f.count >= 8 else { return .damaged }
            let count = Int(f[2]) | Int(f[3]) << 8
            let crc = UInt32(f[4]) | UInt32(f[5]) << 8 | UInt32(f[6]) << 16 | UInt32(f[7]) << 24
            guard batch == f[1], bytes.count == count * Record.size, CRC32.of(bytes) == crc else { return .damaged }
            let records = stride(from: 0, to: bytes.count, by: Record.size).compactMap {
                Record(bytes: bytes[$0..<($0 + Record.size)])
            }
            return .batch(id: f[1], count: count, readings: records.compactMap { Reading($0) },
                          parts: records.compactMap { WorkoutPart($0) }, totals: records.compactMap { DayTotal($0) })
        case 0x12:
            reset()
            return .empty
        case 0x13:
            return .hint
        case 0x14:
            // Not a part of a batch, and may come in the middle of one: what is collected stays
            guard f.count >= 5 else { return nil }
            return .plans(UInt32(f[1]) | UInt32(f[2]) << 8 | UInt32(f[3]) << 16 | UInt32(f[4]) << 24)
        case 0x15:
            // Not a part of a batch either
            guard f.count >= LiveWorkout.size else { return nil }
            return .live(LiveWorkout(frame: f))
        default:
            return nil
        }
    }
}

/// A workout on the watch as it is right now. Mirrors LIVE_STATE in the watch app's HealthLinkProtocol.kt.
/// It is only ever shown: nothing of it is stored.
struct LiveWorkout: Equatable {
    enum Phase: UInt8 {
        case starting = 1, going, paused
    }

    /// Bytes on the wire.
    static let size = 19

    var phase: Phase
    var kind: Workout.Kind
    /// Nil while the watch can't read it, as in a pause.
    var heartRate: Int?
    /// 1 to 5, or 0 under half of the highest heart rate.
    var zone: Int
    /// How long it has gone without the pauses, when the watch said so.
    var seconds: Int
    var calories: Int
    /// The workout's own, and today's with it.
    var effort, dayEffort: Double
    var sets: Int
    var averageHeartRate, maxHeartRate: Int?
    /// The highest heart rate the zones go by.
    var limit: Int
    var target: EffortTarget?

    /// Nil for a frame that says there is no workout.
    init?(frame f: [UInt8]) {
        guard f.count >= LiveWorkout.size, f[0] == 0x15, let phase = Phase(rawValue: f[1]) else { return nil }
        func some(_ byte: UInt8) -> Int? { byte == 0 ? nil : Int(byte) }
        self.phase = phase
        kind = Workout.Kind(rawValue: Int(f[2])) ?? .other
        heartRate = some(f[3])
        zone = min(Int(f[4]), 5)
        seconds = Int(UInt32(f[5]) | UInt32(f[6]) << 8 | UInt32(f[7]) << 16 | UInt32(f[8]) << 24)
        calories = Int(f[9]) | Int(f[10]) << 8
        effort = Double(f[11]) / 10
        dayEffort = Double(f[12]) / 10
        sets = Int(f[13])
        averageHeartRate = some(f[14])
        maxHeartRate = some(f[15])
        limit = Int(f[16])
        target = f[17] == 0 && f[18] == 0 ? nil : EffortTarget(from: Double(f[17]), to: Double(f[18]))
    }

    /// How long it has gone at a moment after the watch's word of it came. A pause stands still.
    func elapsed(at now: Date, since said: Date) -> Int {
        phase == .going ? seconds + Swift.max(0, Int(now.timeIntervalSince(said))) : seconds
    }

    /// 1934 is "32:14", and an hour more "1:32:14".
    static func clock(_ seconds: Int) -> String {
        let s = Swift.max(seconds, 0)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func of(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(0xFFFF_FFFF) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
}
