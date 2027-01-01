// Plain swiftc checks of the parts that need no phone; see run.sh.
import Foundation

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { exit(1) }
}

func bytes(_ hex: String) -> Data {
    var data = Data()
    var i = hex.startIndex
    while i < hex.endIndex {
        let j = hex.index(i, offsetBy: 2)
        data.append(UInt8(hex[i..<j], radix: 16)!)
        i = j
    }
    return data
}

@main
struct Checks {
    static func main() throws {
        // The same bytes as HealthLinkTest.kt in the watch app. Change both together.
        let records = "100701004668699b010000004668699b0100000000914202004668699b010000e0d96c699b0100000080a043"
        let end = "1107020006601874"
        let expected = [
            Reading(kind: .heartRate, startMs: 1_767_000_000_000, endMs: 1_767_000_000_000, value: 72.5),
            Reading(kind: .steps, startMs: 1_767_000_000_000, endMs: 1_767_000_300_000, value: 321),
        ]
        var a = FrameAssembler()
        check(a.add(bytes(records)) == nil, "records alone are not a batch yet")
        check(a.add(bytes(end)) == .batch(id: 7, count: 2, readings: expected, parts: []), "the watch's bytes decode")
        _ = a.add(bytes(records))
        check(a.add(bytes("1107020006601875")) == .damaged, "a wrong checksum is noticed")
        check(a.add(bytes(end)) == .damaged, "an end without its records is noticed")
        check(a.add(bytes("1208")) == .empty, "nothing waiting")
        check(a.add(bytes("1308")) == .hint, "new readings waiting")
        check(LinkProtocol.pull(maxFrame: 182) == Data([1, 182, 0, 48]), "pull")
        check(LinkProtocol.pull(maxFrame: 9000) == Data([1, 0, 2, 48]), "pull is capped at 512")
        check(LinkProtocol.ack(batch: 7, count: 258) == Data([2, 7, 2, 1]), "ack")

        check(LinkProtocol.score(percent: 74, day: 20_454) == Data([3, 74, 0xE6, 0x4F, 0, 0]), "score")

        // Also in HealthLinkTest.kt
        let workoutBytes = "100920004668699b01000040bd83699b0100000000803f21004668699b01000040bd83699b0100000080d44422004668699b01000040bd83699b0100000080544323004668699b01000040bd83699b0100000000004325004668699b0100004"
            + "0bd83699b0100000000c84129004668699b01000040bd83699b010000000016442b004668699b01000040bd83699b0100000000964330004668699b01000040bd83699b0100000000404130014668699b01000040bd83699b01000000002041"
        _ = a.add(bytes(workoutBytes))
        guard case .batch(9, 9, let none, let parts)? = a.add(bytes("110909003cb0db32")) else {
            return check(false, "a workout's bytes decode")
        }
        check(none.isEmpty && parts.count == 9, "a workout's bytes decode")
        let gym = ReadingStore()
        try gym.add([], parts: Array(parts.dropFirst()))
        check(gym.workouts().isEmpty, "half a workout waits for the rest")
        try gym.add([], parts: parts)
        let workouts = gym.workouts()
        check(workouts.count == 1, "a workout sent twice is stored once")
        let w = workouts[0]
        check(w.kind == .strength && w.seconds == 1700 && w.calories == 212.5 && w.averageHeartRate == 128
              && w.maxHeartRate == nil && w.load == 25 && w.zones == [600, 0, 300, 0, 0] && w.reps == [12, 10], "the workout is whole")

        try recovery()
        try file()

        let store = ReadingStore()
        try store.add(expected)
        try store.add(expected)
        let waiting = store.notInAppleHealth(kinds: Set(Reading.Kind.allCases), limit: 10)
        check(waiting.map(\.reading) == expected, "a batch sent twice is stored once")
        store.markInAppleHealth(waiting.map(\.id))
        check(store.notInAppleHealth(kinds: Set(Reading.Kind.allCases), limit: 10).isEmpty, "marked as saved in Apple Health")
        let day = DateInterval(start: expected[0].start.addingTimeInterval(-60), duration: 3600)
        check(store.total(.steps, in: day) == 321, "steps total")
        check(store.readings(.heartRate, in: day).first?.value == 72.5, "heart rate list")

        let later = expected[0].start.addingTimeInterval(2 * 3600)
        let first = store.takeForShortcuts(.steps, now: later)
        check(first.count == 1 && first[0].value == 321, "Shortcuts gets the finished hour")
        check(store.takeForShortcuts(.steps, now: later).isEmpty, "and gets it only once")
        check(store.takeForShortcuts(.heartRate, now: expected[0].start.addingTimeInterval(60)).isEmpty, "an unfinished period waits")
        print("All checks passed")
    }

    /// The app's own folder has a space in its name too.
    static func file() throws {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: place) }
        let folder = place.appending(path: "Application Support")
        let file = folder.appending(path: "readings.sqlite")
        let reading = Reading(kind: .steps, startMs: 1000, endMs: 2000, value: 3)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data().write(to: folder)
        let store = ReadingStore(file: file)
        check((try? store.add([reading])) == nil, "nothing counts as stored while the file can't be opened")
        try FileManager.default.removeItem(at: folder)
        try store.add([reading])
        check(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)), "the same store works once it can")
        check(ReadingStore(file: file).notInAppleHealth(kinds: [.steps], limit: 9).map(\.reading) == [reading], "readings are still there after a restart")
    }

    static func recovery() throws {
        check(Recovery.score(resting: 55, usual: 55, hoursAsleep: 8) == 85, "a usual night")
        check(Recovery.score(resting: 63, usual: 55, hoursAsleep: 5) < 40, "a high heart rate and little sleep")
        check(Recovery.score(resting: 90, usual: 55, hoursAsleep: 1) == 1, "never below 1")
        check(Recovery.score(resting: 40, usual: 55, hoursAsleep: 10) == 100, "never above 100")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let today = calendar.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        let store = ReadingStore()
        func night(_ back: Int, from: Double, to: Double, rate: Double, sleep: Bool = true) throws {
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            func ms(_ hour: Double) -> Int64 { Int64((day.timeIntervalSince1970 + hour * 3600) * 1000) }
            var readings = stride(from: from, to: to, by: 0.25).map {
                Reading(kind: .heartRate, startMs: ms($0), endMs: ms($0), value: rate)
            }
            // Two halves with a short time awake between them
            let middle = (from + to) / 2
            if sleep {
                readings.append(Reading(kind: .sleep, startMs: ms(from), endMs: ms(middle), value: 1))
                readings.append(Reading(kind: .sleep, startMs: ms(middle + 0.5), endMs: ms(to), value: 1))
            }
            try store.add(readings)
        }
        let noon = today.addingTimeInterval(12 * 3600)
        try night(2, from: -1, to: 7.5, rate: 56)
        try night(1, from: 0, to: 8.5, rate: 58)
        try night(0, from: 1, to: 9.5, rate: 57)
        func latest(_ now: Date) -> Recovery { Recovery.history(days: 1, store: store, now: now, calendar: calendar)[0] }
        check(latest(noon).score == nil && latest(noon).nightsBefore == 2, "no score before three nights are known")
        try night(3, from: 0, to: 8, rate: 57, sleep: false)
        let r = latest(noon)
        check(r.resting == 57 && r.usual == 57 && r.hoursAsleep == 8 && r.score == 85, "a night in two halves is one night")
        let tomorrow = today.addingTimeInterval(24 * 3600)
        try night(-1, from: 0, to: 3, rate: 70, sleep: false)
        check(latest(tomorrow.addingTimeInterval(3 * 3600)).score == nil, "no score in the middle of the night")
        check(latest(tomorrow.addingTimeInterval(9 * 3600)).score == 10, "without sleep, the heart rate alone counts")
        let short = ReadingStore()
        func at(_ hour: Double) -> Int64 { Int64((today.timeIntervalSince1970 + hour * 3600) * 1000) }
        try short.add([Reading(kind: .sleep, startMs: at(3), endMs: at(5), value: 1), Reading(kind: .sleep, startMs: at(14), endMs: at(16), value: 1)])
        check(Recovery.history(days: 1, store: short, now: noon, calendar: calendar)[0].hoursAsleep == 2, "a very short night still counts")
        let nap = ReadingStore()
        try nap.add([Reading(kind: .sleep, startMs: at(14), endMs: at(16), value: 1)])
        check(Recovery.history(days: 1, store: nap, now: noon, calendar: calendar)[0].hoursAsleep == nil, "a nap isn't a night")
    }
}
