import Foundation
import XCTest

@testable import DiveTap

final class FocusTests: XCTestCase {
    private let work = "local.board"
    private let window = CodexWindow(pid: 10, launch: 1, number: 20)
    private var dir: URL!
    private var fake: Fake!
    private var runner: Runner!
    private var restored: [CodexWindow] = []
    private var now = Date().timeIntervalSince1970

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        fake = Fake()
        fake.afterCommit = { [unowned self] in
            self.fake.floor += 1
            self.fake.nativeID = self.fake.floor
        }
        runner = Runner(
            ledger: try Ledger(root: dir), source: fake, desktop: fake, now: { [unowned self] in self.now },
            returnTarget: window, restore: record)
    }

    override func tearDownWithError() throws {
        runner = nil
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    private func record(_ target: CodexWindow, _ time: Double) -> String {
        restored.append(target)
        return "restored"
    }

    private func step(_ key: String) throws -> Request {
        try Request(["task": "Inspect the board", "focus_app": work, "key": key, "wait_seconds": 0])
    }

    func testDirectThenAsyncInOneSessionEachRestoreExactlyOnce() throws {
        fake.mode = "done"
        fake.proof = true
        runner.restore = { [unowned self] window, time in
            XCTAssertEqual(self.fake.didCheck, 1)
            XCTAssertNil(self.runner.ledger.tickets.last?.returnTarget)
            return self.record(window, time)
        }
        let first = try Request([
            "task": "Inspect", "mode": "act", "key": "one", "focus_app": work,
            "check_app": work, "check_text": "New",
        ])
        let direct = try runner.run(first)
        XCTAssertEqual(direct["status"] as? String, "verified")
        XCTAssertEqual(direct["focus"] as? String, "restored")
        XCTAssertEqual(try runner.run(first)["reused"] as? Bool, true)
        XCTAssertEqual(restored, [window])

        fake.afterCommit = { [unowned self] in
            self.fake.mode = "active"
            self.fake.floor += 1
            self.fake.nativeID = self.fake.floor
        }
        let second = CodexWindow(pid: 10, launch: 1, number: 21)
        runner.returnTarget = second
        let pending = try runner.run(step("two"))
        XCTAssertEqual(pending["focus"] as? String, "pending")
        let id = try XCTUnwrap(pending["id"] as? String)
        XCTAssertEqual(try runner.result(id: id, wait: 0)["status"] as? String, "pending")
        XCTAssertEqual(restored, [window])
        runner = nil
        runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake, restore: record)
        fake.mode = "done"
        let answer = try runner.result(args: ["key": "two"], defaultWait: 0)
        XCTAssertEqual(answer["focus"] as? String, "restored")
        _ = try runner.result(id: id, wait: 0)
        XCTAssertEqual(restored, [window, second])
        XCTAssertEqual(fake.workApps, [work, work])
    }

    func testIdleWatcherWaitsWithoutLockAndLaterPollDoesNotRefocus() throws {
        _ = try runner.run(step("idle"))
        let ticket = try XCTUnwrap(runner.ledger.tickets.last)
        let observer = PendingFocus(ticket: ticket, source: fake)
        func tick() -> Bool {
            observer.poll(cancelled: { false }, ledger: { try Ledger(root: dir) }, desktop: fake, restore: record)
        }
        XCTAssertTrue(tick())
        fake.mode = "done"
        XCTAssertTrue(tick(), "The caller still owns the ledger lock")
        XCTAssertTrue(restored.isEmpty)
        runner = nil
        XCTAssertFalse(tick())
        XCTAssertEqual(restored, [window])
        XCTAssertFalse(tick())
        runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake, restore: record)
        XCTAssertEqual(try runner.result(id: ticket.id, wait: 0)["focus"] as? String, "restored")
        XCTAssertEqual(restored, [window])
        XCTAssertEqual(fake.count, 1)
    }

    func testMixedOriginsUseOnlyTheWindowSavedForEachStep() throws {
        fake.mode = "done"
        _ = try runner.run(step("codex"))
        var external = CodexWindow(pid: 31, launch: 8, number: 17)
        external.external = true
        external.chromeOrigin = ChromePosition(window: digest("window"), tab: digest("tab"))
        runner.returnTarget = external
        let advance = fake.afterCommit
        fake.afterCommit = { [unowned self] in
            try advance()
            self.fake.mode = "active"
        }
        let id = try XCTUnwrap(try runner.run(step("other"))["id"] as? String)
        fake.afterCommit = advance
        runner = nil
        runner = Runner(
            ledger: try Ledger(root: dir), source: fake, desktop: fake, returnTarget: window, restore: record)
        fake.mode = "done"
        let result = try runner.result(id: id, wait: 0)
        XCTAssertEqual(result["focus"] as? String, "restored")
        XCTAssertNil(runner.ledger.tickets.last?.returnTarget)
        _ = try runner.result(id: id, wait: 0)
        _ = try runner.run(step("codex-again"))
        XCTAssertEqual(restored, [window, external, window])
        XCTAssertEqual(fake.count, 3)
    }

    func testLegacyReceiptsRemainCodexOnly() throws {
        let old = Data(#"{"pid":10,"launch":1,"number":20}"#.utf8)
        let decoded = try JSONDecoder().decode(CodexWindow.self, from: old)
        XCTAssertEqual(decoded, window)
        XCTAssertNil(decoded.external)
        XCTAssertNil(decoded.chromeOrigin)
    }

    func testDelayedRecordPreservesReturnTargetAcrossPollsWithoutResubmitting() throws {
        fake.mode = "absent"
        let request = try step("delayed")
        let id = try XCTUnwrap(try runner.run(request)["id"] as? String)
        now += 20
        let pending = try runner.result(id: id, wait: 0)
        XCTAssertEqual(pending["status"] as? String, "pending")
        XCTAssertEqual(pending["focus"] as? String, "pending")
        XCTAssertTrue(restored.isEmpty)
        now += 15
        fake.mode = "done"
        let answer = try runner.result(id: id, wait: 0)
        XCTAssertEqual(answer["status"] as? String, "reported")
        XCTAssertEqual(answer["focus"] as? String, "restored")
        XCTAssertEqual(try runner.run(request)["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 1)
        XCTAssertEqual(restored, [window])
    }

    func testCancellationAndLateReadsNeverStealFocus() throws {
        _ = try runner.run(step("cancel"))
        let ticket = try XCTUnwrap(runner.ledger.tickets.last)
        let observer = PendingFocus(ticket: ticket, source: fake)
        XCTAssertFalse(observer.poll(cancelled: { true }))
        runner.interrupted = { true }
        let cancelled = try runner.result(id: ticket.id, wait: 0)
        XCTAssertEqual(cancelled["code"] as? String, "wait_cancelled")
        runner.interrupted = { false }
        fake.mode = "done"
        XCTAssertEqual(try runner.result(id: ticket.id, wait: 0)["focus"] as? String, "skipped")
        XCTAssertTrue(restored.isEmpty)
    }

    func testExpiredAndSupersededReceiptsCannotActivate() throws {
        let pending = try runner.run(step("old"))
        now += CodexWindow.lifetime + 1
        fake.mode = "done"
        let expired = try runner.result(id: XCTUnwrap(pending["id"] as? String), wait: 0)
        XCTAssertEqual(expired["focus"] as? String, "skipped")
        fake.afterCommit = { [unowned self] in
            self.fake.nativeID += 1
            self.fake.floor = self.fake.nativeID + 1
        }
        let result = try runner.run(step("superseded"))
        XCTAssertEqual(result["status"] as? String, "reported")
        XCTAssertEqual(result["focus"] as? String, "skipped")
        XCTAssertTrue(restored.isEmpty)
    }

    func testNoFocusOnOptOutReplayOrOlderLedger() throws {
        let stay = try Request(["task": "Read", "key": "one", "return_to_codex": false, "wait_seconds": 0])
        let receipt = try runner.run(stay)
        XCTAssertNil(receipt["focus"])
        runner = nil
        let file = dir.appendingPathComponent("receipts.json")
        let old = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(old.contains("returnTarget"))
        XCTAssertFalse(old.contains("focusOutcome"))
        fake.mode = "done"
        runner = Runner(
            ledger: try Ledger(root: dir), source: fake, desktop: fake, returnTarget: window, restore: record)
        let duplicate = try runner.run(Request(["task": "Read", "key": "one", "return_to_codex": true]))
        XCTAssertEqual(duplicate["reused"] as? Bool, true)
        XCTAssertTrue(restored.isEmpty)
        XCTAssertEqual(fake.count, 1)
    }

    func testNoReturnOnUnconfirmedOrMalformedResult() throws {
        fake.mode = "done"
        fake.reply = "OK <answer>"
        let first = try runner.run(step("malformed"))
        XCTAssertEqual(first["status"] as? String, "pending")
        now += 2
        let problem = try runner.result(args: ["key": "malformed"], defaultWait: 0)
        XCTAssertEqual(problem["status"] as? String, "unconfirmed")
        fake.reply = "OK transient"
        _ = try runner.result(args: ["key": "malformed"], defaultWait: 0)
        XCTAssertTrue(restored.isEmpty)
    }

    func testUIFailureKeepsReplyAndConsumesTarget() throws {
        fake.mode = "done"
        runner.restore = { [unowned self] target, _ in
            self.restored.append(target)
            return "window_changed"
        }
        let result = try runner.run(step("changed"))
        XCTAssertEqual(result["answer"] as? String, "a sample")
        XCTAssertEqual(result["focus"] as? String, "window_changed")
        _ = try runner.run(step("changed"))
        XCTAssertEqual(restored, [window])
        XCTAssertEqual(fake.count, 1)
    }
}
