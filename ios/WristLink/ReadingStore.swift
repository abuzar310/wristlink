import Foundation
import SQLite3

/// Every reading the watch has sent, kept on this iPhone only.
final class ReadingStore: @unchecked Sendable {
    struct Failure: Error { let message: String }

    struct Stored {
        let id: Int64
        let reading: Reading
    }

    static let shared: ReadingStore = {
        #if DEBUG
        if Demo.isOn { return ReadingStore() }
        #endif
        return ReadingStore(file: URL.applicationSupportDirectory.appending(path: "readings.sqlite"))
    }()

    private let file: URL?
    private let queue = DispatchQueue(label: "readings")
    private var db: OpaquePointer?

    /// Without a file everything stays in memory, which is for checks and the demo only.
    init(file: URL? = nil) { self.file = file }

    /// Opens the file when it's first needed. While that isn't possible, such as before the first
    /// unlock after a restart, adding fails, so the watch keeps its readings. The next use tries again.
    private func open() throws -> OpaquePointer {
        if let db { return db }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var opened: OpaquePointer?
        // percentEncoded: path() alone writes the space in "Application Support" as %20, and there is no such folder
        guard sqlite3_open(file?.path(percentEncoded: false) ?? ":memory:", &opened) == SQLITE_OK, let opened,
              sqlite3_exec(opened, Self.tables, nil, nil, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(opened))
            sqlite3_close(opened)
            throw Failure(message: message)
        }
        db = opened
        return opened
    }

    private static let tables = """
        CREATE TABLE IF NOT EXISTS reading (
          kind INTEGER NOT NULL, start INTEGER NOT NULL, stop INTEGER NOT NULL, value REAL NOT NULL,
          health INTEGER NOT NULL DEFAULT 0, shortcut INTEGER NOT NULL DEFAULT 0,
          UNIQUE (kind, start, stop));
        CREATE TABLE IF NOT EXISTS workout_part (
          field INTEGER NOT NULL, start INTEGER NOT NULL, stop INTEGER NOT NULL, value REAL NOT NULL,
          UNIQUE (field, start, stop));
        CREATE TABLE IF NOT EXISTS day_total (
          kind INTEGER NOT NULL, day INTEGER NOT NULL, at INTEGER NOT NULL, value REAL NOT NULL,
          UNIQUE (kind, day));
        CREATE TABLE IF NOT EXISTS workout_in_health (stop INTEGER PRIMARY KEY);
        """

    deinit { sqlite3_close(db) }

    // MARK: Writing

    /// Stores all of them or throws. A reading that's here already is left as it is, and of a day's
    /// totals the one counted last stays.
    func add(_ readings: [Reading], parts: [WorkoutPart] = [], totals: [DayTotal] = []) throws {
        try queue.sync {
            try run("BEGIN")
            do {
                for r in readings {
                    try run("INSERT OR IGNORE INTO reading (kind, start, stop, value) VALUES (?, ?, ?, ?)",
                            [.int(Int64(r.kind.rawValue)), .int(r.startMs), .int(r.endMs), .real(r.value)])
                }
                for p in parts {
                    try run("INSERT OR IGNORE INTO workout_part (field, start, stop, value) VALUES (?, ?, ?, ?)",
                            [.int(Int64(p.field.rawValue)), .int(p.startMs), .int(p.endMs), .real(p.value)])
                }
                for t in totals {
                    try run("""
                        INSERT INTO day_total (kind, day, at, value) VALUES (?, ?, ?, ?)
                        ON CONFLICT (kind, day) DO UPDATE SET at = excluded.at, value = excluded.value
                        WHERE excluded.at >= day_total.at
                        """, [.int(Int64(t.kind.rawValue)), .int(t.dayMs), .int(t.atMs), .real(t.value)])
                }
                try run("COMMIT")
            } catch {
                try? run("ROLLBACK")
                throw error
            }
        }
    }

    func markInAppleHealth(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        queue.sync { try? run("UPDATE reading SET health = 1 WHERE rowid IN (\(ids.map(String.init).joined(separator: ",")))") }
    }

    /// A workout is known by its end, which all its parts share.
    func markInAppleHealth(_ workout: Workout) {
        queue.sync { try? run("INSERT OR IGNORE INTO workout_in_health (stop) VALUES (?)", [.int(workout.endMs)]) }
    }

    // MARK: Reading

    /// Oldest first.
    func notInAppleHealth(kinds: Set<Reading.Kind>, limit: Int) -> [Stored] {
        let list = kinds.map { String($0.rawValue) }.joined(separator: ",")
        return queue.sync {
            stored("SELECT rowid, kind, start, stop, value FROM reading WHERE health = 0 AND kind IN (\(list)) ORDER BY start, kind LIMIT \(limit)")
        }
    }

    func readings(_ kind: Reading.Kind, in span: DateInterval) -> [Reading] {
        queue.sync {
            stored("SELECT rowid, kind, start, stop, value FROM reading WHERE kind = ? AND start >= ? AND start < ? ORDER BY start",
                   [.int(Int64(kind.rawValue)), .int(ms(span.start)), .int(ms(span.end))]).map(\.reading)
        }
    }

    /// Newest first.
    func workouts() -> [Workout] {
        let parts = queue.sync {
            rows("SELECT field, start, stop, value FROM workout_part") { s -> WorkoutPart? in
                guard let field = WorkoutPart.Field(rawValue: UInt8(clamping: sqlite3_column_int64(s, 0))) else { return nil }
                return WorkoutPart(field: field, startMs: sqlite3_column_int64(s, 1), endMs: sqlite3_column_int64(s, 2),
                                   value: sqlite3_column_double(s, 3))
            }
        }
        return Workout.assemble(parts)
    }

    /// The workouts Apple Health doesn't have yet, oldest first. One that ends when it starts is left
    /// out for good: Apple Health takes no workout without a length.
    func workoutsNotInAppleHealth() -> [Workout] {
        let there = Set(queue.sync { rows("SELECT stop FROM workout_in_health") { sqlite3_column_int64($0, 0) } })
        return workouts().filter { !there.contains($0.endMs) && $0.endMs > $0.startMs }.sorted { $0.startMs < $1.startMs }
    }

    func total(_ kind: Reading.Kind, in span: DateInterval) -> Double {
        readings(kind, in: span).reduce(0) { $0 + $1.value }
    }

    /// The totals of the days that start in the span, oldest first.
    func dayTotals(_ kind: DayTotal.Kind, in span: DateInterval) -> [DayTotal] {
        queue.sync {
            rows("SELECT day, at, value FROM day_total WHERE kind = ? AND day >= ? AND day < ? ORDER BY day",
                 [.int(Int64(kind.rawValue)), .int(ms(span.start)), .int(ms(span.end))]) { s in
                DayTotal(kind: kind, dayMs: sqlite3_column_int64(s, 0), atMs: sqlite3_column_int64(s, 1), value: sqlite3_column_double(s, 2))
            }
        }
    }

    /// A day's total, or nil if the watch hasn't sent one. The watch's midnight may be a little off this iPhone's.
    func dayTotal(_ kind: DayTotal.Kind, on day: Date, calendar: Calendar = .current) -> Double? {
        let start = calendar.startOfDay(for: day)
        return dayTotals(kind, in: DateInterval(start: start.addingTimeInterval(-3 * 3600), duration: 24 * 3600)).last?.value
    }

    /// The watch app counts the heart's work outside workouts towards a day's effort: it has sent such
    /// a total at least once. From then on a day without one had none.
    var countsWholeDays: Bool {
        queue.sync {
            !rows("SELECT 1 FROM day_total WHERE kind = ? LIMIT 1", [.int(Int64(DayTotal.Kind.load.rawValue))]) { _ in true }.isEmpty
        }
    }

    /// What Shortcuts hasn't had yet, in finished periods only: ten-minute averages for heart rate,
    /// hourly totals for the rest. Each reading is handed over once.
    func takeForShortcuts(_ kind: Reading.Kind, now: Date = .now, limit: Int = 100) -> [Reading] {
        let period: Int64 = kind == .heartRate ? 10 * 60_000 : 60 * 60_000
        let finished = ms(now) / period * period
        return queue.sync {
            let waiting = stored(
                "SELECT rowid, kind, start, stop, value FROM reading WHERE shortcut = 0 AND kind = ? AND start < ? ORDER BY start",
                [.int(Int64(kind.rawValue)), .int(finished)])
            let groups = Dictionary(grouping: waiting) { $0.reading.startMs / period }.sorted { $0.key < $1.key }.prefix(limit)
            let ids = groups.flatMap { $0.value.map(\.id) }
            guard !ids.isEmpty,
                  (try? run("UPDATE reading SET shortcut = 1 WHERE rowid IN (\(ids.map(String.init).joined(separator: ",")))")) != nil
            else { return [] }
            return groups.map { _, group in
                let sum = group.reduce(0) { $0 + $1.reading.value }
                return Reading(
                    kind: kind,
                    startMs: group[0].reading.startMs,
                    endMs: group.map(\.reading.endMs).max()!,
                    value: kind == .heartRate ? (sum / Double(group.count)).rounded() : sum)
            }
        }
    }

    // MARK: SQLite

    private enum Value { case int(Int64), real(Double) }

    private func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        let db = try open()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(message: String(cString: sqlite3_errmsg(db)))
        }
        for (i, value) in values.enumerated() {
            switch value {
            case .int(let n): sqlite3_bind_int64(statement, Int32(i + 1), n)
            case .real(let x): sqlite3_bind_double(statement, Int32(i + 1), x)
            }
        }
        return statement
    }

    private func run(_ sql: String, _ values: [Value] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
    }

    private func stored(_ sql: String, _ values: [Value] = []) -> [Stored] {
        rows(sql, values) { s in
            guard let kind = Reading.Kind(rawValue: UInt8(clamping: sqlite3_column_int64(s, 1))) else { return nil }
            return Stored(id: sqlite3_column_int64(s, 0), reading: Reading(
                kind: kind,
                startMs: sqlite3_column_int64(s, 2),
                endMs: sqlite3_column_int64(s, 3),
                value: sqlite3_column_double(s, 4)))
        }
    }

    private func rows<T>(_ sql: String, _ values: [Value] = [], _ read: (OpaquePointer) -> T?) -> [T] {
        guard let statement = try? prepare(sql, values) else { return [] }
        defer { sqlite3_finalize(statement) }
        var found: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let row = read(statement) { found.append(row) }
        }
        return found
    }
}
