import Foundation

/// Deterministic fixture for installation checks. Runs the production request,
/// binding, title parsing, recovery and deduplication paths without using an app.
private final class Simulation: Desktop, TaskSource {
    let identity = "synthetic"
    var sends = 0
    var completed = false
    var prompt = ""
    func latest() -> Int64 { 8 }

    func prepareBrowser(_ intent: BrowserIntent, explicitApp: Bool) throws -> BrowserSelection? {
        throw BrowserPicker.unavailable
    }

    func submit(_ text: String, focusApp: String?, browser: BrowserSelection?, commit: () throws -> Void) throws {
        try commit()
        sends += 1
        prompt = text
    }

    func lookup(_ ticket: Ticket) throws -> NativeTask? {
        guard digest(prompt) == ticket.promptHash else { throw TaskStore.changed }
        let response = #"OK {"check":"Layout","code":"A17"} "# + ticket.marker
        return NativeTask(
            id: 9, submission: "demo", state: completed ? "done" : "active",
            reason: nil, title: completed ? response : nil)
    }

    func baseline(_ check: Check) throws -> Evidence { throw TaskStore.changed }
    func verify(_ evidence: Evidence) -> Bool { false }
}

func offlineDemo() throws -> Object {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("divetap-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let fixture = Simulation()
    let runner = Runner(ledger: try Ledger(root: directory), source: fixture, desktop: fixture)
    let request = try Request([
        "task": "Which check failed? Read its code.", "fields": ["check", "code"],
        "key": "demo-1", "wait_seconds": 0,
    ])
    let first = try runner.run(request)
    fixture.completed = true
    guard let id = first["id"] as? String, first["status"] as? String == "pending" else {
        throw Problem("demo_failed", "The synthetic request did not return a ticket.")
    }
    let outcome = try runner.result(id: id, wait: 0)
    let replay = try runner.run(request)
    guard outcome["data"] as? [String: String] == ["check": "Layout", "code": "A17"],
        replay["id"] as? String == id, replay["reused"] as? Bool == true, fixture.sends == 1
    else {
        throw Problem("demo_failed", "The synthetic recovery check failed.")
    }
    return [
        "status": "simulated", "source": "offline_fixture", "steps": ["pending", "reported", "reused"],
        "simulated_submissions": fixture.sends, "data": outcome["data"]!, "verified": false, "desktop_used": false,
    ]
}
