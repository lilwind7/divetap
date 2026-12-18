// Local benchmark for the real receipt reader. No desktop, network or Skydive data.
// Compile this file with Sources/DiveTap/*.swift excluding main.swift.
import Foundation
import SQLite3

private final class Writer: @unchecked Sendable {
    private let db: OpaquePointer
    private let lock = NSLock()
    private var inserted = 0.0
    init(_ file: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(file.path, &handle) == SQLITE_OK, let handle else { throw TaskStore.changed }
        db = handle
        try sql(
            "PRAGMA journal_mode=WAL; PRAGMA user_version=4; CREATE TABLE tasks (id INTEGER PRIMARY KEY, record BLOB NOT NULL);"
        )
    }
    deinit { sqlite3_close(db) }

    func sql(_ text: String) throws {
        guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else { throw TaskStore.changed }
    }

    func schedule(prompt: String, marker: String, delay: Int) {
        let blob = encode([
            "source": "typed", "state": "done", "reason": "success",
            "request": prompt, "title": "OK sample " + marker, "submission_id": UUID().uuidString,
        ])
        .replacingOccurrences(of: "'", with: "''")
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) {
            self.lock.lock()
            defer { self.lock.unlock() }
            do {
                try self.sql("INSERT INTO tasks(record) VALUES(CAST('\(blob)' AS BLOB))")
                self.inserted = clockNow()
            } catch {
                self.inserted = 0
            }
        }
    }

    func latency() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return (clockNow() - inserted) * 1000
    }
}

@main
enum ReceiptBenchmark {
    static func main() {
        do { try run() } catch {
            print((error as? Problem)?.code ?? "benchmark_error")
            exit(1)
        }
    }

    static func run() throws {
        let fm = FileManager.default
        guard let path = realpath(fm.temporaryDirectory.path, nil) else { throw TaskStore.changed }
        defer { free(path) }
        let tmp = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        let profile = tmp.appendingPathComponent(String(repeating: "a", count: 64))
        try fm.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let writer = try Writer(profile.appendingPathComponent("primary.sqlite3"))
        let store = try TaskStore(root: tmp)
        let ledger = try Ledger(root: tmp.appendingPathComponent("ledger"))
        let runner = Runner(ledger: ledger, source: store, desktop: MacDesktop())
        let request = try Request(["task": "Read the local test label"])
        // Cover the 120 ms fallback interval evenly without aligning to the timer.
        for index in 0..<30 {
            let delay = 2 + ((index * 7) % 30) * 4
            let ticket = try Ticket(request, source: store, evidence: nil, time: Date().timeIntervalSince1970)
            try ledger.save(ticket)
            writer.schedule(prompt: request.prompt(marker: ticket.marker), marker: ticket.marker, delay: delay)
            let result = try runner.result(id: ticket.id, wait: 2)
            let latency = writer.latency()
            guard result["answer"] as? String == "sample", latency < 2_000 else { throw TaskStore.changed }
            print(encode(["delay_ms": delay, "receipt_ms": (latency * 100).rounded() / 100]))
        }
    }
}
