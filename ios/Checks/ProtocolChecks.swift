// Plain swiftc checks of Protocol.swift and ReadingStore.swift; see run.sh.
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
        check(a.add(bytes(end)) == .batch(id: 7, count: 2, readings: expected), "the watch's bytes decode")
        _ = a.add(bytes(records))
        check(a.add(bytes("1107020006601875")) == .damaged, "a wrong checksum is noticed")
        check(a.add(bytes(end)) == .damaged, "an end without its records is noticed")
        check(a.add(bytes("1208")) == .empty, "nothing waiting")
        check(a.add(bytes("1308")) == .hint, "new readings waiting")
        check(LinkProtocol.pull(maxFrame: 182) == Data([1, 182, 0]), "pull")
        check(LinkProtocol.pull(maxFrame: 9000) == Data([1, 0, 2]), "pull is capped at 512")
        check(LinkProtocol.ack(batch: 7, count: 258) == Data([2, 7, 2, 1]), "ack")

        let store = try ReadingStore(path: ":memory:")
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
}
