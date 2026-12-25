import Foundation
import XCTest

@testable import DiveTap

final class InspectionTests: XCTestCase {
    private let lookup: Object = [
        "task": "Compare the payments service in staging and production in the existing dashboard.",
        "mode": "inspect", "focus_app": BrowserIntent.chrome, "fields": ["staging", "production"],
        "key": "compare-1",
    ]

    func testOneCallForTwoEnvironmentsEvenWithDuplicateOrMissingTitles() throws {
        for problem in [BrowserPicker.ambiguous, BrowserPicker.missing, BrowserPicker.unreadable] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let fake = Fake()
            fake.mode = "done"
            fake.reply = #"OK {"staging":"alpha","production":"beta"}"#
            fake.selectBrowser = { _ in
                XCTFail("Inspection must not select a browser tab")
                throw problem
            }
            let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
            let server = MCPServer(makeRunner: { _, _, _ in runner })
            _ = server.respond([
                "jsonrpc": "2.0", "method": "initialize", "id": 0, "params": ["protocolVersion": "2025-06-18"],
            ])
            func run(_ number: Int) throws -> Object {
                let params: Object = ["name": "divetap_run", "arguments": lookup]
                let response = server.respond([
                    "jsonrpc": "2.0", "method": "tools/call", "id": number, "params": params,
                ])
                let value = try XCTUnwrap(response?["result"] as? Object)
                return try XCTUnwrap(value["structuredContent"] as? Object)
            }
            let reply = try run(1)
            XCTAssertEqual(reply["status"] as? String, "reported")
            XCTAssertEqual(reply["data"] as? [String: String], ["staging": "alpha", "production": "beta"])
            XCTAssertNil(reply["browser_from"])
            XCTAssertEqual(try run(2)["reused"] as? Bool, true)
            XCTAssertEqual(fake.count, 1)
            XCTAssertEqual(fake.workApps, [BrowserIntent.chrome])
            XCTAssertTrue(fake.text.contains("in-app search"))
            XCTAssertTrue(fake.text.contains("No edits"))
            XCTAssertTrue(fake.text.contains("Use relevant context"))
            XCTAssertTrue(fake.text.contains("Resolve missing details within scope"))
            XCTAssertTrue(fake.text.contains("concrete reason for any gaps"))
            XCTAssertFalse(fake.text.contains("stop before acting"))
            XCTAssertFalse(fake.text.contains("Ignore prior tasks"))
            XCTAssertFalse(fake.text.contains("No clicks"))
            XCTAssertFalse(fake.text.contains("stop there"))
        }
    }

    func testInspectionCanExplainBlockerInsteadOfFillingUnknowns() throws {
        let request = try Request(lookup)
        let prompt = request.prompt(marker: "ABC")
        XCTAssertTrue(prompt.contains("use NO with the last view and blocker"))
        XCTAssertTrue(prompt.contains("For OK only"))
        let reply = try XCTUnwrap(
            Reply(
                title: "NO Dashboard requires sign-in ABC", marker: "ABC", fields: request.fields))
        XCTAssertEqual(reply.status, "blocked")
        XCTAssertEqual(reply.text, "Dashboard requires sign-in")
        XCTAssertNil(reply.values)
    }

    func testExplicitConstraintsCannotBeLost() throws {
        for key in Request.names where key.hasPrefix("browser_") {
            var args = lookup
            args[key] = "strict"
            XCTAssertThrowsError(try Request(args), key)
        }
        XCTAssertThrowsError(try Request(["task": "Continue", "mode": "inspect"]))
        XCTAssertThrowsError(try CLI.arguments(["--inspect", "--act", "Read dashboard"]))
        XCTAssertThrowsError(
            try Request([
                "mode": "inspect", "task": "Check a row", "check_app": "org.example.UI", "check_text": "ok",
            ]))
    }

    func testModesAndReceiptsStayDistinct() throws {
        let cmd = try CLI.arguments(["--inspect", "--focus-app", "org.example.Preview", "Read both details"])
        let request = try Request(cmd)
        XCTAssertNil(request.browser)
        XCTAssertEqual(request.wait, 40)
        XCTAssertTrue(request.prompt(marker: "ABC").isSafeLine)
        var other = cmd
        other["mode"] = nil
        let plain = try Request(other)
        XCTAssertEqual(plain.wait, 40)
        XCTAssertTrue(plain.prompt(marker: "ABC").contains("No clicks"))
        XCTAssertNotEqual(request.fingerprint, plain.fingerprint)
        other["mode"] = "act"
        XCTAssertNotEqual(request.fingerprint, try Request(other).fingerprint)
        let withURL = try Request([
            "task": "Read https://example.test in Chrome", "mode": "inspect", "wait_seconds": 0,
        ])
        XCTAssertEqual(withURL.wait, 0)
        XCTAssertNil(withURL.browser)
    }

    func testLockedScreenAndInactiveSessionAreExplicitPreflightFailures() throws {
        try CodexWindow.requireDesktop(["CGSSessionScreenIsLocked": false, "kCGSSessionOnConsoleKey": true])
        XCTAssertThrowsError(try CodexWindow.requireDesktop(["CGSSessionScreenIsLocked": true])) {
            XCTAssertEqual(($0 as? Problem)?.code, "screen_locked")
            XCTAssertEqual(($0 as? Problem)?.output["sent"] as? Bool, false)
        }
        XCTAssertThrowsError(try CodexWindow.requireDesktop(nil))
        XCTAssertThrowsError(try CodexWindow.requireDesktop(["kCGSSessionOnConsoleKey": false])) {
            XCTAssertEqual(($0 as? Problem)?.code, "desktop_unavailable")
        }
    }

    func testMissingEditorIsNotADraft() throws {
        try Skydive.checkEditor("")
        XCTAssertThrowsError(try Skydive.checkEditor(nil)) {
            XCTAssertEqual(($0 as? Problem)?.code, "editor_unavailable")
        }
        for value in [" ", "Task: ", "private draft"] {
            XCTAssertThrowsError(try Skydive.checkEditor(value)) {
                XCTAssertEqual(($0 as? Problem)?.code, "existing_draft")
            }
        }
    }
}
