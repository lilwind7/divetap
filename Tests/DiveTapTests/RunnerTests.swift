import Foundation
import XCTest

@testable import DiveTap

final class Fake: Desktop, TaskSource {
    var identity = "fixture"
    var count = 0
    var mode = "active"
    var reply = "OK a sample"
    var submission = "first"
    var onWait: (() -> Void)?
    func waitForChange(_ seconds: Double) {
        if let onWait { onWait() } else { pump(seconds) }
    }
    var beforeCommit: () throws -> Void = {}
    var afterCommit: () throws -> Void = {}
    var proof = false
    var didCheck = 0
    var text = ""
    var floor: Int64 = 42
    var nativeID: Int64 = 43
    var reason: String?
    var workApps: [String?] = []
    var selectBrowser: (BrowserIntent) throws -> BrowserSelection? = { _ in nil }
    func prepareBrowser(_ intent: BrowserIntent, explicitApp: Bool) throws -> BrowserSelection? {
        try selectBrowser(intent)
    }
    func submit(_ text: String, focusApp: String?, browser: BrowserSelection?, commit: () throws -> Void) throws {
        workApps.append(focusApp)
        self.text = text
        try beforeCommit()
        try commit()
        count += 1
        try afterCommit()
    }

    func latest() -> Int64 { floor }

    func lookup(_ ticket: Ticket) throws -> NativeTask? {
        if mode == "absent" { return nil }
        return NativeTask(
            id: nativeID, submission: submission, state: mode, reason: reason, title: reply + " " + ticket.marker)
    }

    func baseline(_ check: Check) throws -> Evidence {
        Evidence(check: check, pid: 100, launch: 1)
    }

    func verify(_ evidence: Evidence) -> Bool {
        didCheck += 1
        return proof
    }
}

final class RunnerTests: XCTestCase {
    var dir: URL!
    var fake: Fake!
    var runner: Runner!
    let args: Object = ["task": "Read the check", "wait_seconds": 0]
    var now = Date().timeIntervalSince1970

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        fake = Fake()
        runner = Runner(
            ledger: try Ledger(root: dir), source: fake, desktop: fake, now: { [unowned self] in self.now })
    }

    override func tearDownWithError() throws {
        runner = nil
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    func testRestartAndDuplicate() throws {
        let request = try Request(args)
        let sent = try runner.run(request)
        XCTAssertEqual(sent["status"] as? String, "pending")
        XCTAssertNotNil(sent["dispatch_ms"] as? Int)
        let id = try XCTUnwrap(sent["id"] as? String)
        XCTAssertThrowsError(try Ledger(root: dir))
        runner = nil
        fake.mode = "done"
        runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let result = try runner.result(id: id, wait: 0)
        XCTAssertEqual(result["status"] as? String, "reported")
        XCTAssertNil(result["dispatch_ms"])
        XCTAssertEqual(result["answer"] as? String, "a sample")
        XCTAssertEqual(result["verified"] as? Bool, false)
        XCTAssertEqual(try runner.run(request)["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 1)
    }

    func testLaunchOptionDoesNotResendAStoredStep() throws {
        let task = try Request(["task": "Inspect", "key": "retry", "wait_seconds": 0])
        let sent = try runner.run(task)
        fake.mode = "done"
        let retried = try runner.run(Request(["task": "Inspect", "key": "retry", "launch": true]))
        XCTAssertEqual(retried["reused"] as? Bool, true)
        XCTAssertEqual(sent["id"] as? String, retried["id"] as? String)
        XCTAssertEqual(fake.count, 1)
    }

    func testDurableTicketBeforeReturnEvenOnDisconnect() throws {
        fake.afterCommit = { throw Problem("lost", "disconnect") }
        let request = try Request(args)
        let status = try runner.run(request)
        XCTAssertEqual(status["status"] as? String, "unconfirmed")
        fake.mode = "done"
        XCTAssertEqual(try runner.run(request)["answer"] as? String, "a sample")
        XCTAssertEqual(fake.count, 1)
    }

    func testChangedSubmissionAndReasonCannotClaimSuccess() throws {
        let first = try runner.run(Request(args))
        let id = try XCTUnwrap(first["id"] as? String)
        fake.mode = "done"
        fake.submission = "another"
        XCTAssertEqual(try runner.result(id: id, wait: 0)["code"] as? String, "store_changed")
        fake.submission = "first"
        fake.reason = "failed"
        XCTAssertEqual(try runner.result(id: id, wait: 0)["status"] as? String, "unconfirmed")
    }

    func testUnrelatedNativeTaskRacingCommit() throws {
        fake.beforeCommit = { [unowned self] in self.fake.floor += 1 }
        XCTAssertThrowsError(try runner.run(Request(args)))
        XCTAssertEqual(fake.count, 0)
        XCTAssertTrue(runner.ledger.tickets.isEmpty)
    }

    func testCancellationBeforeSend() throws {
        runner.interrupted = { true }
        XCTAssertThrowsError(try runner.run(Request(args)))
        XCTAssertEqual(fake.count, 0)
    }

    func testTransientBusyOnlyWaitsOnTheSameDraft() throws {
        var t = 0.0
        let busy = Problem("busy", "fixture")
        try Skydive.confirmIdle(
            inspect: { if t < 1.3 { throw busy } }, unchanged: { true },
            now: { t }, pause: { t += $0 })
        XCTAssertGreaterThanOrEqual(t, 1.3)
        XCTAssertThrowsError(
            try Skydive.confirmIdle(
                inspect: { throw busy }, unchanged: { false }, pause: { _ in XCTFail("Changed draft") })
        ) { XCTAssertEqual(($0 as? Problem)?.code, "focus_lost") }
        XCTAssertThrowsError(
            try Skydive.confirmIdle(
                inspect: { throw Problem("voice_active", "fixture") }, unchanged: { true },
                pause: { _ in XCTFail("Voice must stop the handoff immediately") }))
        t = 0
        XCTAssertThrowsError(
            try Skydive.confirmIdle(
                inspect: { throw busy }, unchanged: { true }, now: { t }, pause: { t += $0 })
        ) { XCTAssertEqual($0 as? Problem, busy) }
        XCTAssertLessThan(t, 4.1)
        XCTAssertEqual(fake.count, 0)
    }

    func testExplicitKeyCanRecoverWithoutDispatch() throws {
        let input = try Request(["task": "Get label", "key": "entry-91", "wait_seconds": 0])
        let sent = try runner.run(input)
        fake.mode = "done"
        let answer = try runner.result(args: ["key": "entry-91"], defaultWait: 0)
        XCTAssertEqual(sent["id"] as? String, answer["id"] as? String)
        XCTAssertThrowsError(try runner.result(args: ["key": "unknown"], defaultWait: 0))
        XCTAssertThrowsError(try runner.result(args: ["key": "entry-91", "id": "ambiguous"], defaultWait: 0))
        XCTAssertEqual(fake.count, 1)
    }

    func testImplicitDuplicateIsLocalToOneClient() throws {
        fake.mode = "done"
        let first = try runner.run(Request(args, scope: "chat-a"))
        let second = try runner.run(Request(args, scope: "chat-b"))
        XCTAssertNotEqual(first["id"] as? String, second["id"] as? String)
        XCTAssertEqual(fake.count, 2)
        fake.reply = "OK changed"
        let lookup = try runner.result(id: XCTUnwrap(second["id"] as? String), wait: 0, scopeHash: digest("chat-b"))
        XCTAssertEqual(lookup["code"] as? String, "store_changed")
    }

    func testBusyAndExplicitKey() throws {
        let keyed = try Request(["task": "A", "key": "job-1", "wait_seconds": 0])
        _ = try runner.run(keyed)
        XCTAssertThrowsError(try runner.run(Request(args)))
        XCTAssertThrowsError(try runner.run(Request(["key": "job-1", "task": "B"])))
        now += 200
        XCTAssertEqual(try runner.run(keyed)["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 1)
    }

    func testNoRecordCannotBeMistakenForCompletion() throws {
        fake.mode = "absent"
        let id = try XCTUnwrap(try runner.run(Request(args))["id"] as? String)
        XCTAssertThrowsError(try runner.run(Request(["task": "Other task"])))
        now += 35
        XCTAssertEqual(try runner.result(id: id, wait: 0)["status"] as? String, "pending")
        XCTAssertThrowsError(try runner.run(Request(["task": "Other task"]))) {
            XCTAssertEqual(($0 as? Problem)?.code, "in_flight")
        }
        now += 11
        XCTAssertEqual(try runner.result(id: id, wait: 0)["code"] as? String, "no_matching_record")
        XCTAssertEqual(fake.count, 1)
    }

    func testVerificationIsIndependentAndSticky() throws {
        fake.mode = "done"
        let request = try Request([
            "mode": "act", "task": "Use the demo", "check_app": "local.lab",
            "check_text": "Expected 482", "context": "A private hint", "key": "private-key",
        ])
        let out = try runner.run(request)
        XCTAssertEqual(out["status"] as? String, "unverified")
        XCTAssertTrue(fake.text.contains("A private hint"))
        XCTAssertFalse(fake.text.contains("Expected 482"))
        fake.proof = true
        XCTAssertEqual(try runner.run(request)["status"] as? String, "unverified")
        XCTAssertEqual(fake.didCheck, 1)
        let file = dir.appendingPathComponent("receipts.json")
        let data = try String(contentsOf: file, encoding: .utf8)
        for text in ["Expected 482", "A private hint", "a sample", "Use the demo", "private-key"] {
            XCTAssertFalse(data.contains(text))
        }
        let flags = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(flags[.posixPermissions] as? Int, 0o600)
    }

    func testPositiveIndependentProof() throws {
        fake.mode = "done"
        fake.proof = true
        let out = try runner.run(
            Request([
                "mode": "act", "task": "Click Try once in the test board.", "check_app": "local.app",
                "check_text": "Ok",
            ]))
        XCTAssertEqual(out["status"] as? String, "verified")
        XCTAssertEqual(out["verified"] as? Bool, true)
    }

    func testAnswerCheckSurvivesRestartAndCannotUpgradeReportedToVerified() throws {
        let request = try Request(["task": "Read code", "expect_answer": "004238", "wait_seconds": 0])
        let sent = try runner.run(request)
        let id = try XCTUnwrap(sent["id"] as? String)
        XCTAssertNil(sent["answer_match"])
        XCTAssertFalse(fake.text.contains("004238"))
        runner = nil
        fake.mode = "done"
        fake.reply = "OK 004238"
        runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let out = try runner.result(id: id, wait: 0)
        XCTAssertEqual(out["answer_match"] as? Bool, true)
        XCTAssertEqual(out["status"] as? String, "reported")
        XCTAssertEqual(out["verified"] as? Bool, false)
        let saved = try String(contentsOf: dir.appendingPathComponent("receipts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("004238"))
        XCTAssertThrowsError(try runner.run(Request(["task": "Read code"]))) {
            XCTAssertEqual(($0 as? Problem)?.code, "check_conflict")
        }
        XCTAssertEqual(fake.count, 1)
    }

    func testWrongAnswerOverridesLabelSuccessAndDoesNotRedispatch() throws {
        fake.mode = "done"
        fake.proof = true
        fake.reply = "OK 4238"
        var input: Object = [
            "key": "same-step", "mode": "act", "task": "Show code", "check_app": "local.lab",
            "check_text": "Opened", "expect_answer": "004238",
        ]
        let result = try runner.run(Request(input))
        XCTAssertEqual(result["label_match"] as? Bool, true)
        XCTAssertEqual(result["answer_match"] as? Bool, false)
        XCTAssertEqual(result["status"] as? String, "unverified")
        XCTAssertEqual(result["answer"] as? String, "4238")
        input["expect_answer"] = "4238"
        XCTAssertThrowsError(try runner.run(Request(input))) {
            XCTAssertEqual(($0 as? Problem)?.code, "check_conflict")
        }
        let saved = try runner.result(args: ["key": "same-step"], defaultWait: 0)
        XCTAssertEqual(saved["answer_match"] as? Bool, false)
        XCTAssertEqual(fake.count, 1)
    }

    func testFollowUpDoesNotInheritPriorFactsOrRetryAQuestion() throws {
        fake.mode = "done"
        fake.reply = "OK A-102"
        let first = try Request(["task": "Read the order ID.", "context": "East only."])
        XCTAssertEqual(try runner.run(first)["answer"] as? String, "A-102")

        fake.reply = "ASK Which order in West?"
        let next = try Request(
            ["task": "Open the order.", "mode": "act", "context": "West only.", "fields": ["status"]],
            scope: "private-thread")
        let result = try runner.run(next)
        XCTAssertTrue(fake.text.contains("West only."))
        XCTAssertTrue(fake.text.contains("This request alone sets scope and permissions"))
        for hidden in ["East", "A-102", "private-thread"] {
            XCTAssertFalse(fake.text.contains(hidden))
        }
        XCTAssertEqual(result["status"] as? String, "needs_input")
        XCTAssertEqual(result["question"] as? String, "Which order in West?")
        XCTAssertNil(result["data"])
        XCTAssertEqual(try runner.run(next)["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 2)
    }

    func testQuestionsCannotPassAnAnswerCheck() throws {
        fake.mode = "done"
        fake.reply = "ASK Which account?"
        let result = try runner.run(Request(["task": "Read code", "expect_answer": "Which account?"]))
        XCTAssertEqual(result["status"] as? String, "needs_input")
        XCTAssertNil(result["answer_match"])
    }

    func testBrokenTitleNeverSucceeds() throws {
        fake.mode = "done"
        fake.reply = "OK <answer>"
        let sent = try runner.run(Request(["task": "Check", "wait_seconds": 0]))
        now += 2
        let out = try runner.result(id: XCTUnwrap(sent["id"] as? String), wait: 0)
        XCTAssertEqual(out["code"] as? String, "missing_or_invalid_title")
        XCTAssertNil(out["answer"])
    }

    func testBlockedAndQuestion() throws {
        fake.mode = "done"
        fake.reply = "ASK Which row?"
        XCTAssertEqual(try runner.run(Request(args))["question"] as? String, "Which row?")
        fake.reply = "NO Not visible"
        XCTAssertEqual(try runner.run(Request(["task": "Another"]))["reason"] as? String, "Not visible")
    }
}
