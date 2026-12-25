import Foundation
import XCTest

@testable import DiveTap

final class RecoveryTests: XCTestCase {
    func testDefaultsWaitForUsefulWorkAndRespectExplicitWaits() throws {
        for mode in ["observe", "inspect", "act"] {
            var args: Object = ["task": "Check the build dashboard", "mode": mode]
            XCTAssertEqual(try Request(args).wait, 40)
            for seconds in [0, 1, 25, 45] {
                args["wait_seconds"] = seconds
                XCTAssertEqual(try Request(args).wait, seconds)
            }
        }
        for tool in Tools.catalog where ["divetap_run", "divetap_result"].contains(tool["name"] as? String ?? "") {
            let schema = try XCTUnwrap(tool["inputSchema"] as? Object)
            let props = try XCTUnwrap(schema["properties"] as? Object)
            let wait = try XCTUnwrap(props["wait_seconds"] as? Object)
            XCTAssertEqual(wait["default"] as? Int, 40)
        }
    }

    func testFailedProbeThenOneAuthorizedLookupThroughMCP() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        fake.mode = "done"
        fake.reply = "OK Both builds passed"
        var probes = 0
        fake.selectBrowser = { _ in
            probes += 1
            throw BrowserPicker.ambiguous
        }
        let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let server = MCPServer(makeRunner: { _, _, _ in runner })
        _ = server.respond([
            "jsonrpc": "2.0", "method": "initialize", "params": ["protocolVersion": "2025-06-18"], "id": 0,
        ])
        func call(_ args: Object) throws -> Object {
            let params: Object = ["name": "divetap_run", "arguments": args]
            let response = server.respond(["jsonrpc": "2.0", "method": "tools/call", "params": params, "id": 1])
            let output = try XCTUnwrap(response?["result"] as? Object)
            return try XCTUnwrap(output["structuredContent"] as? Object)
        }
        var args: Object = [
            "key": "check-builds-17", "mode": "observe", "task": "Read the dashboard",
            "browser_title_contains": "dashboard",
        ]
        let error = try call(args)
        XCTAssertEqual(error["sent"] as? Bool, false)
        XCTAssertNil(error["id"])
        XCTAssertTrue((error["next"] as? String)?.contains("Do not poll") == true)
        XCTAssertEqual(fake.count, 0)
        XCTAssertTrue(runner.ledger.tickets.isEmpty)
        args["browser_title_contains"] = nil
        args["mode"] = "inspect"
        args["task"] = "Compare staging and production on the build dashboard"
        let answer = try call(args)
        XCTAssertEqual(answer["answer"] as? String, "Both builds passed")
        XCTAssertEqual(probes, 1)
        XCTAssertEqual(fake.count, 1)
        XCTAssertEqual(try call(args)["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 1)
    }

    func testNoReceiptAdviceNeverCoversUncertainOrConflictingWork() {
        for problem in [
            BrowserPicker.windowChanged, BrowserPicker.expired, BrowserPicker.originChanged, BrowserPicker.missing,
            Problem.invalid("bad input"), Problem("focus_lost", ""),
        ] {
            XCTAssertEqual(problem.runFailure["sent"] as? Bool, false)
            XCTAssertTrue((problem.runFailure["next"] as? String)?.contains("Do not poll") == true)
        }
        for code in ["key_conflict", "key_unavailable", "in_flight", "internal_error", "dispatch_interrupted"] {
            XCTAssertNil(Problem(code, "").runFailure["sent"])
        }
    }

    func testLateFinalTitleCanSettleDuringOriginalWait() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        fake.mode = "done"
        fake.reply = "OK <answer>"
        var now = Date().timeIntervalSince1970
        var runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        runner.now = { now }
        let sent = try runner.run(Request(["task": "Read the status", "wait_seconds": 0]))
        let id = try XCTUnwrap(sent["id"] as? String)
        now += 2
        fake.onWait = { fake.reply = "OK passed" }
        defer { fake.onWait = nil }
        let final = try runner.result(id: id, wait: 1)
        XCTAssertEqual(final["answer"] as? String, "passed")
        XCTAssertEqual(fake.count, 1)
    }

    func testNativeFailureStopsPollingWithoutReplaying() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        fake.mode = "failed"
        let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let reply = try runner.run(Request(["task": "Review the preview"]))
        XCTAssertEqual(reply["status"] as? String, "unconfirmed")
        XCTAssertTrue((reply["next"] as? String)?.contains("Stop polling") == true)
        XCTAssertNil(reply["sent"])
        XCTAssertEqual(fake.count, 1)
    }
}
