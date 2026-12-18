import AppKit
import Foundation
import SQLite3

struct NativeTask {
    let id: Int64
    let submission: String
    let state: String
    let reason: String?
    let title: String?
}

protocol TaskSource {
    var identity: String { get }
    func latest() throws -> Int64
    func lookup(_ ticket: Ticket) throws -> NativeTask?
    func waitForChange(_ seconds: Double)
}

extension TaskSource {
    func waitForChange(_ seconds: Double) { pump(seconds) }
}

/// A write is just a wake-up hint. A lost event falls back to the ordinary
/// bounded poll. Only the subsequent validated SQLite query can return data.
private final class WALWakeup {
    private let event: DispatchSourceFileSystemObject
    private let signal = DispatchSemaphore(value: 0)

    init?(_ path: String) {
        let fd = open(path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        event = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .global())
        event.setEventHandler { [signal] in signal.signal() }
        event.setCancelHandler { close(fd) }
        event.resume()
    }

    deinit { event.cancel() }

    func wait(_ seconds: Double) {
        _ = signal.wait(timeout: .now() + seconds)
    }
}

/// Read the running app's existing WAL via SQLite. Never guess a profile by recency.
/// Only new, typed rows carrying this ticket's random marker can leave SQLite.
final class TaskStore: TaskSource {
    private static let unavailable = Problem(
        "store_unavailable",
        "Open Skydive and complete a typed task. A single live, supported local task store is required.")
    static let changed = Problem(
        "store_changed",
        "The Skydive profile, schema or matching task changed. Check Skydive before doing anything else.")
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.openai.sky.dive/Tasks")
    private let db: OpaquePointer
    private let root: URL
    private let walPath: String
    private lazy var changes = WALWakeup(walPath)
    let identity: String

    private static func locate(_ root: URL) throws -> (URL, String) {
        func info(_ url: URL, _ type: mode_t) throws -> stat {
            var s = stat()
            guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == type, s.st_uid == getuid() else {
                throw unavailable
            }
            return s
        }
        _ = try info(root, S_IFDIR)
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let profiles = dirs.filter { $0.matches(#"\A[a-fA-F0-9]{64}\z"#) }
        guard profiles.count == 1 else { throw unavailable }
        let path = root.appendingPathComponent(profiles[0])
        _ = try info(path, S_IFDIR)
        let file = path.appendingPathComponent("primary.sqlite3")
        let s = try info(file, S_IFREG)
        for suffix in ["-shm", "-wal"] {
            _ = try info(path.appendingPathComponent("primary.sqlite3" + suffix), S_IFREG)
        }
        return (file, digest("\(profiles[0])/\(s.st_dev)/\(s.st_ino)"))
    }

    init(root: URL = TaskStore.root) throws {
        self.root = root
        let (file, signature) = try Self.locate(root)
        walPath = file.path + "-wal"
        identity = signature
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
            let handle
        else {
            sqlite3_close(handle)
            throw Self.unavailable
        }
        db = handle
        sqlite3_busy_timeout(db, 150)
        guard sqlite3_db_readonly(db, "main") == 1,
            sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;", nil, nil, nil) == SQLITE_OK,
            try number("PRAGMA user_version") == 4,
            try number("SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='tasks'") == 1
        else { throw Self.unavailable }
        try statement(Self.search) { _ in () }
    }

    deinit { sqlite3_close(db) }

    func waitForChange(_ seconds: Double) {
        guard seconds > 0 else { return }
        // The built-in live demo must keep its own AppKit window interactive.
        guard NSApp == nil, let changes else { return pump(seconds) }
        changes.wait(seconds)
    }

    private func statement<T>(_ sql: String, _ work: (OpaquePointer) throws -> T) throws -> T {
        var ptr: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let ptr else { throw Self.unavailable }
        defer { sqlite3_finalize(ptr) }
        return try work(ptr)
    }

    private func number(_ sql: String) throws -> Int64 {
        try statement(sql) { ptr in
            guard sqlite3_step(ptr) == SQLITE_ROW, sqlite3_column_type(ptr, 0) == SQLITE_INTEGER else {
                throw Self.unavailable
            }
            return sqlite3_column_int64(ptr, 0)
        }
    }

    private func verify() throws {
        guard try Self.locate(root).1 == identity, try number("PRAGMA user_version") == 4 else {
            throw Self.changed
        }
    }

    func latest() throws -> Int64 {
        try verify()
        return try number("SELECT ifnull(max(id), 0) FROM tasks")
    }

    private static let search = """
        SELECT id, json_extract(payload,'$.request'), json_extract(payload,'$.submission_id'),
               json_extract(payload,'$.state'), json_extract(payload,'$.reason'), json_extract(payload,'$.title')
        FROM (SELECT id, CAST(record AS TEXT) AS payload FROM tasks WHERE id > ?1)
        WHERE json_valid(payload)
          AND json_extract(payload,'$.source') = 'typed'
          AND instr(json_extract(payload,'$.request'), ?2) > 0
        LIMIT 2
        """

    func lookup(_ ticket: Ticket) throws -> NativeTask? {
        guard identity == ticket.store else { throw Self.changed }
        try verify()
        return try statement(Self.search) { s in
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_int64(s, 1, ticket.floor) == SQLITE_OK,
                sqlite3_bind_text(s, 2, ticket.marker, -1, copy) == SQLITE_OK
            else { throw Self.changed }
            let first = sqlite3_step(s)
            if first == SQLITE_DONE, ticket.row == nil { return nil }
            guard first == SQLITE_ROW else { throw Self.changed }
            func text(_ column: Int32, max: Int = 4096) throws -> String? {
                if sqlite3_column_type(s, column) == SQLITE_NULL { return nil }
                guard sqlite3_column_type(s, column) == SQLITE_TEXT,
                    let raw = sqlite3_column_text(s, column)
                else { throw Self.changed }
                let count = Int(sqlite3_column_bytes(s, column))
                guard count <= max,
                    let utf8 = String(bytes: UnsafeBufferPointer(start: raw, count: count), encoding: .utf8)
                else { throw Self.changed }
                return utf8
            }
            guard let request = try text(1), digest(request) == ticket.promptHash,
                let submission = try text(2), !submission.isEmpty, let state = try text(3)
            else { throw Self.changed }
            let result = NativeTask(
                id: sqlite3_column_int64(s, 0), submission: digest(submission), state: state,
                reason: try text(4), title: try text(5, max: 32_768))
            guard sqlite3_step(s) == SQLITE_DONE else { throw Self.changed }
            return result
        }
    }
}
