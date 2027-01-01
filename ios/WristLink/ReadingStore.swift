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
        """

    deinit { sqlite3_close(db) }

    // MARK: Writing

    /// Stores all of them or throws. A reading that's here already is left as it is.
    func add(_ readings: [Reading], parts: [WorkoutPart] = []) throws {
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

    func total(_ kind: Reading.Kind, in span: DateInterval) -> Double {
        readings(kind, in: span).reduce(0) { $0 + $1.value }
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
