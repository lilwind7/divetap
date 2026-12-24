import AppKit
import XCTest

@testable import DiveTap

/// Opt-in. Exercises the child board and, if explicitly enabled, the user's
/// existing Codex window. No Skydive or network.
final class WindowTests: XCTestCase {
    func testLocalProof() throws {
        guard let binary = ProcessInfo.processInfo.environment["DIVETAP_TEST_EXECUTABLE"] else {
            throw XCTSkip("Set DIVETAP_TEST_EXECUTABLE to test a disposable AppKit window.")
        }
        let checkFocus = ProcessInfo.processInfo.environment["DIVETAP_TEST_FOCUS"] == "1"
        var origin: CodexWindow?
        let started = Date().timeIntervalSince1970
        var previous: CodexWindow?
        defer { _ = previous?.restore(since: started) }
        if checkFocus {
            let host = try XCTUnwrap(CodexWindow.host())
            let (signed, root, window) = try XCTUnwrap(CodexWindow.identify(host))
            if !root.flag("Frontmost") {
                previous = try XCTUnwrap(CodexWindow.capture(true, workApp: OfficialApp.hostID))
                XCTAssertTrue(bringForward(host, root: root, window: window))
            }
            origin = try XCTUnwrap(CodexWindow.capture(nil))
            XCTAssertEqual(origin, signed)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents = dir.appendingPathComponent("Board.app/Contents")
        let exe = contents.appendingPathComponent("MacOS/divetap")
        let fm = FileManager.default
        try fm.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.copyItem(at: URL(fileURLWithPath: binary), to: exe)
        let bundle = "local.divetap.lab"
        let plist: NSDictionary = [
            "CFBundleIdentifier": bundle, "CFBundleExecutable": "divetap",
            "CFBundleName": "DiveTap Lab", "CFBundlePackageType": "APPL", "LSUIElement": true,
        ]
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        let child = Process()
        child.executableURL = exe
        child.arguments = ["lab"]
        let pipe = Pipe()
        child.standardOutput = pipe
        _ = NSWorkspace.shared.runningApplications.count
        let start = Date().timeIntervalSince1970
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        let info = try JSONSerialization.jsonObject(with: pipe.fileHandleForReading.availableData) as? Object
        let text = try XCTUnwrap(info?["expected_label"] as? String)
        let host = MacDesktop()
        let target = Check(bundle: bundle, targetHash: digest(text))
        let evidence = try host.baseline(target)
        XCTAssertEqual(evidence.pid, child.processIdentifier)
        XCTAssertThrowsError(try host.baseline(Check(bundle: bundle, targetHash: digest("Build checks")))) {
            error in
            XCTAssertEqual((error as? Problem)?.code, "already_present")
        }
        // Only address this test child by its PID.
        let app = AXUIElementCreateApplication(child.processIdentifier)
        let window = try XCTUnwrap(app.element("FocusedWindow") ?? app.element("MainWindow"))
        let buttons = window.children.filter { $0.string("Role") == "AXButton" && $0.string("Title") == "View log" }
        XCTAssertEqual(buttons.count, 3)
        for button in buttons {
            guard button.press() else { return XCTFail("Cannot activate fixture button") }
            _ = try JSONSerialization.jsonObject(with: pipe.fileHandleForReading.availableData)
            if window.find({ $0.string("Value") == text }) != nil { break }
        }
        XCTAssertTrue(host.verify(evidence))
        if let origin {
            let codex = AXUIElementCreateApplication(origin.pid)
            // An accessory app can finish drawing without gaining focus.
            // Establish the starting condition before testing the snapshot.
            XCTAssertEqual(try host.showWorkApp(bundle).processIdentifier, child.processIdentifier)
            XCTAssertTrue(until(1) { app.flag("Frontmost") })
            let board = try XCTUnwrap(CodexWindow.capture(nil, workApp: OfficialApp.hostID, fromMCP: true))
            XCTAssertEqual(board.pid, child.processIdentifier)
            XCTAssertEqual(board.external, true)
            XCTAssertNil(CodexWindow.capture(false, fromMCP: true))
            var fromBoard = origin
            fromBoard.work = .init(pid: child.processIdentifier, launch: board.launch)
            let other = CodexWindow(pid: origin.pid, launch: origin.launch, number: origin.number &+ 1)
            XCTAssertEqual(other.restore(since: start), "window_changed")
            XCTAssertFalse(codex.flag("Frontmost"))
            var stale = fromBoard
            stale.work = .init(pid: child.processIdentifier, launch: 0)
            XCTAssertEqual(stale.restore(since: start), "foreground_changed")
            XCTAssertFalse(codex.flag("Frontmost"))
            XCTAssertEqual(fromBoard.restore(since: start), "restored")
            XCTAssertTrue(codex.flag("Frontmost"))
            let stored = try JSONDecoder().decode(CodexWindow.self, from: JSONEncoder().encode(board))
            XCTAssertEqual(stored.restore(since: start), "restored")
            XCTAssertTrue(app.flag("Frontmost"))
            XCTAssertEqual(fromBoard.restore(since: start), "restored")
            XCTAssertTrue(codex.flag("Frontmost"))
            let again = Date().timeIntervalSince1970
            let next = try XCTUnwrap(CodexWindow.capture(nil, workApp: bundle))
            XCTAssertEqual(next, fromBoard)
            XCTAssertEqual(try host.showWorkApp(bundle).processIdentifier, child.processIdentifier)
            XCTAssertTrue(app.flag("Frontmost"))
            XCTAssertEqual(next.restore(since: again), "restored")
            XCTAssertTrue(codex.flag("Frontmost"))
            XCTAssertEqual(CodexWindow.capture(nil), origin)
        }
    }
}
