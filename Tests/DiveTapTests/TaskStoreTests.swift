import Foundation
import SQLite3
import XCTest

@testable import DiveTap

/// Exercise the actual SQLite flags, JSON extraction and WAL visibility with
/// a disposable writer. These tests never open a user's task store.
final class TaskStoreTests: XCTestCase {
    var dir: URL!
    var writer: OpaquePointer?
    var file: URL!

    override func setUpWithError() throws {
        // The usual /var/folders path traverses /var, a symlink that SQLite's
        // NOFOLLOW option correctly rejects. Use its canonical macOS path.
        let path = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(path) }
        dir = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("divetap-store-\(UUID().uuidString)")
        let profile = dir.appendingPathComponent(String(repeating: "a", count: 64))
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        file = profile.appendingPathComponent("primary.sqlite3")
        XCTAssertEqual(sqlite3_open(file.path, &writer), SQLITE_OK)
        try sql(
            "PRAGMA journal_mode=WAL; PRAGMA user_version=4; CREATE TABLE tasks (id INTEGER PRIMARY KEY, record BLOB NOT NULL);"
        )
    }

    override func tearDownWithError() throws {
        sqlite3_close(writer)
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    func sql(_ query: String) throws {
        guard sqlite3_exec(writer, query, nil, nil, nil) == SQLITE_OK else {
            throw Problem("fixture", "SQLite fixture failure")
        }
    }

    func add(
        _ prompt: String, title: String, state: String = "done", source: String = "typed",
        submission: String = "sample"
    ) throws {
        let row = encode([
            "request": prompt, "source": source, "state": state, "title": title,
            "submission_id": submission,
        ]).replacingOccurrences(of: "'", with: "''")
        try sql("INSERT INTO tasks (record) VALUES (CAST('\(row)' AS BLOB))")
    }

    func testOnlyNewTypedExactRequestIsReturned() throws {
        try add("old", title: "private old reply")
        let store = try TaskStore(root: dir)
        let request = try Request(["task": "What's the label? 中文 👀"])
        let ticket = try Ticket(request, source: store, evidence: nil, time: 0)
        let prompt = request.prompt(marker: ticket.marker)
        XCTAssertEqual(ticket.floor, 1)
        try add("unrelated", title: "OK extra \(ticket.marker)")
        try add(prompt, title: "OK spoken \(ticket.marker)", source: "spoken_summary")
        XCTAssertNil(try store.lookup(ticket))
        try add(prompt, title: "pending", state: "active")
        XCTAssertEqual(try store.lookup(ticket)?.state, "active")
        try sql(
            "UPDATE tasks SET record=json_set(CAST(record AS TEXT), '$.state','done','$.title','OK 确认 \(ticket.marker)') WHERE id=4"
        )
        XCTAssertEqual(try store.lookup(ticket)?.title, "OK 确认 \(ticket.marker)")
        try add(prompt, title: "OK duplicate \(ticket.marker)")
        XCTAssertThrowsError(try store.lookup(ticket))
    }

    func testMarkerAloneInsufficient() throws {
        let store = try TaskStore(root: dir)
        let ticket = try Ticket(Request(["task": "Read it"]), source: store, evidence: nil, time: 0)
        try add("Different task \(ticket.marker)", title: "OK mismatch \(ticket.marker)")
        XCTAssertThrowsError(try store.lookup(ticket))
    }

    func testWakeupIsOnlyAHintAndNeverAReceipt() throws {
        let store = try TaskStore(root: dir)
        let request = try Request(["task": "Read the local test label"])
        let ticket = try Ticket(request, source: store, evidence: nil, time: 0)
        store.waitForChange(0.001)
        try add("unrelated", title: "OK extra \(ticket.marker)")
        store.waitForChange(0.12)
        XCTAssertNil(try store.lookup(ticket))
        try add(request.prompt(marker: ticket.marker), title: "OK label \(ticket.marker)")
        store.waitForChange(0.12)
        XCTAssertEqual(try store.lookup(ticket)?.title, "OK label \(ticket.marker)")
    }

    func testAmbiguousProfileStopsExistingConnection() throws {
        let store = try TaskStore(root: dir)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(String(repeating: "b", count: 64)),
            withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.latest())
        XCTAssertThrowsError(try TaskStore(root: dir))
    }

    func testSchemaChangeStopsReading() throws {
        let store = try TaskStore(root: dir)
        try sql("PRAGMA user_version=5;")
        XCTAssertThrowsError(try store.latest())
        XCTAssertThrowsError(try TaskStore(root: dir))
    }

    func testWillNotRecreateSidecars() throws {
        try sql("PRAGMA journal_mode=DELETE;")
        sqlite3_close(writer)
        writer = nil
        let wal = file.path + "-wal"
        XCTAssertFalse(FileManager.default.fileExists(atPath: wal))
        XCTAssertThrowsError(try TaskStore(root: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: wal))
    }

    func testCannotFollowDatabaseSymlink() throws {
        let other = file.deletingLastPathComponent().appendingPathComponent("moved")
        try FileManager.default.moveItem(at: file, to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertThrowsError(try TaskStore(root: dir))
    }
}
