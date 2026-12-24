import Foundation

/// Built only for tests. The synthetic desktop survives process replacement.
/// A file counts sends independently of the receipt ledger.
private final class RecordedDesktop: Desktop, TaskSource {
    let identity = "recorded"
    let root: URL
    let tab = ChromeTab(process: .init(pid: 41, launch: 3), id: "test-tab", address: "https://board.example.test/")!
    var counter: URL { root.appendingPathComponent("sends") }

    init(_ root: URL) { self.root = root }

    func latest() throws -> Int64 {
        if !FileManager.default.fileExists(atPath: counter.path) { return 0 }
        guard let count = Int64(try String(contentsOf: counter, encoding: .utf8)) else { throw TaskStore.changed }
        return count
    }

    func lookup(_ ticket: Ticket) throws -> NativeTask? {
        guard try latest() > ticket.floor else { return nil }
        let pending =
            (try? String(contentsOf: root.appendingPathComponent("pending"), encoding: .utf8))
            == String(ticket.floor + 1)
        return NativeTask(
            id: ticket.floor + 1, submission: ticket.id, state: pending ? "running" : "done",
            reason: nil, title: pending ? nil : "OK synthetic " + ticket.marker)
    }

    func prepareBrowser(_ intent: BrowserIntent, explicitApp: Bool) throws -> BrowserSelection? {
        guard intent.pinned == tab || intent.target == .url("https://board.example.test/") else {
            throw BrowserPicker.unavailable
        }
        return BrowserSelection(outcome: .tab, app: nil, chrome: .selected(tab), valid: { true })
    }

    func submit(_ text: String, focusApp: String?, browser: BrowserSelection?, commit: () throws -> Void) throws {
        try commit()
        try String(try latest() + 1).write(to: counter, atomically: true, encoding: .utf8)
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("disconnect").path) {
            // Simulate a broken transport after dispatch, before a reply.
            _exit(23)
        }
    }

    func baseline(_ check: Check) throws -> Evidence { throw TaskStore.changed }
    func verify(_ evidence: Evidence) -> Bool { false }

    func runner() throws -> Runner {
        var runner = Runner(
            ledger: try Ledger(root: root.appendingPathComponent("receipts")),
            source: self, desktop: self)
        runner.beginJourney = { _, _ in ChromeJourney(inventory: nil, destination: nil, acting: false) }
        runner.completeJourney = { _, _ in ChromeLanding(.sameTab, self.tab) }
        return runner
    }
}

@main
enum ReconnectFixture {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { exit(2) }
        let root = URL(fileURLWithPath: CommandLine.arguments[2])
        let fake = RecordedDesktop(root)
        #if LEGACY_RECEIPT
            // Compile this path with the actual 0.8.0 sources. Its MCP identity
            // is the old random process nonce, even for a recognized Codex chat.
            let request = try Request([
                "task": "Open board", "browser_url": "https://board.example.test/", "key": "legacy",
            ])
            let result = try fake.runner().run(request)
            print(result["browser_from"] as! String)
        #else
            MCPServer(makeRunner: { _, _, _ in try fake.runner() }).serve()
        #endif
    }
}
