import Foundation

/// How the app fetches readings from the watch. Mirrors HealthLinkProtocol.kt in the watch app,
/// which describes the messages. Everything is little endian.
enum LinkProtocol {
    static let service = "521b7443-b550-4dd7-849e-a08623dd0301"
    static let control = "521b7443-b550-4dd7-849e-a08623dd0302"
    static let data = "521b7443-b550-4dd7-849e-a08623dd0303"

    static func pull(maxFrame: Int) -> Data {
        let size = UInt16(clamping: min(maxFrame, 512))
        return Data([0x01, UInt8(size & 0xFF), UInt8(size >> 8)])
    }

    static func ack(batch: UInt8, count: Int) -> Data {
        let n = UInt16(clamping: count)
        return Data([0x02, batch, UInt8(n & 0xFF), UInt8(n >> 8)])
    }
}

struct Reading: Equatable {
    enum Kind: UInt8, CaseIterable {
        case heartRate = 1, steps, distance, floors, sleep
    }

    /// Bytes per reading on the wire: kind u8, start and end i64 in milliseconds, value f32.
    static let size = 21

    var kind: Kind
    var startMs: Int64
    var endMs: Int64
    var value: Double

    var start: Date { Date(timeIntervalSince1970: Double(startMs) / 1000) }
    var end: Date { Date(timeIntervalSince1970: Double(endMs) / 1000) }
}

extension Reading {
    /// Nil for a kind this version doesn't know, or a reading that makes no sense.
    init?(bytes b: ArraySlice<UInt8>) {
        guard b.count == Reading.size, let kind = Kind(rawValue: b[b.startIndex]) else { return nil }
        func little(_ offset: Int, _ count: Int) -> UInt64 {
            (0..<count).reduce(0) { $0 | UInt64(b[b.startIndex + offset + $1]) << (8 * UInt64($1)) }
        }
        let start = Int64(bitPattern: little(1, 8))
        let end = Int64(bitPattern: little(9, 8))
        let value = Double(Float(bitPattern: UInt32(little(17, 4))))
        guard end >= start, start > 0, value.isFinite, value > 0 else { return nil }
        self.init(kind: kind, startMs: start, endMs: end, value: value)
    }
}

/// Puts the watch's notifications back together into whole, checked batches.
struct FrameAssembler {
    enum Event: Equatable {
        /// `count` is what the watch sent, which is what it wants acknowledged.
        case batch(id: UInt8, count: Int, readings: [Reading])
        case empty
        case hint
        /// Something went missing: ask again.
        case damaged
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
            guard batch == f[1], bytes.count == count * Reading.size, CRC32.of(bytes) == crc else { return .damaged }
            let readings = stride(from: 0, to: bytes.count, by: Reading.size).compactMap {
                Reading(bytes: bytes[$0..<($0 + Reading.size)])
            }
            return .batch(id: f[1], count: count, readings: readings)
        case 0x12:
            reset()
            return .empty
        case 0x13:
            return .hint
        default:
            return nil
        }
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
