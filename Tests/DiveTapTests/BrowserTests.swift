import AppKit
import XCTest

@testable import DiveTap

final class BrowserTests: XCTestCase {
    private let page = "https://example.test/build/4?team=a#preview"

    func testChromeAuxiliaryWindowOffsetsIndexWithoutChangingFirstWindow() throws {
        var checks = 0
        for index: Int32 in [1, 2, 3] {
            try ChromeFront.check(expected: "42", first: "42", index: index) {
                checks += 1
                return true
            }
        }
        XCTAssertEqual(checks, 2)
        XCTAssertTrue(try ChromeFront.matches("42", first: "42"))
        XCTAssertFalse(try ChromeFront.matches("42", first: "43"))
    }

    func testChromeFrontNeverSubstitutesAnotherWindowOrIgnoresMissingEvidence() {
        for index: Int32 in [1, 2] {
            XCTAssertThrowsError(
                try ChromeFront.check(expected: "42", first: "43", index: index) {
                    XCTFail("The focused frame cannot override a different ID")
                    return true
                }
            ) { XCTAssertEqual($0 as? Problem, BrowserPicker.windowChanged) }
        }
        for id in [nil, ""] as [String?] {
            XCTAssertThrowsError(try ChromeFront.matches("42", first: id))
            XCTAssertThrowsError(try ChromeFront.matches(id, first: "42"))
        }
        for index: Int32 in [0, -1, 2] {
            XCTAssertThrowsError(
                try ChromeFront.check(expected: "42", first: "42", index: index) { index != 2 }
            ) { XCTAssertEqual($0 as? Problem, BrowserPicker.windowUnverified) }
        }
        XCTAssertEqual(BrowserPicker.windowUnverified.output["sent"] as? Bool, false)
    }

    func testChromeWindowBoundsHandleSecondaryDisplayAndRejectMalformedRectangles() {
        func rect(_ edges: [Int16]) -> CGRect? {
            edges.withUnsafeBytes { ChromeFront.bounds(Data($0)) }
        }
        XCTAssertEqual(rect([-100, -1500, 800, -200]), CGRect(x: -1500, y: -100, width: 1300, height: 900))
        XCTAssertNil(rect([1, 2, 3]))
        XCTAssertNil(rect([20, 20, 20, 30]))
        XCTAssertNil(rect([10, 50, 20, 30]))
    }

    func testFrontWindowMismatchAtCommitVetoesDispatchEvenWithIndexOne() throws {
        for change in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let fake = Fake()
            var switched = false
            fake.beforeCommit = { switched = change }
            fake.selectBrowser = { _ in
                BrowserSelection(outcome: .tab, app: nil) {
                    try ChromeFront.check(expected: "42", first: switched ? "43" : "42", index: switched ? 1 : 2) {
                        true
                    }
                    return true
                }
            }
            let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
            let request = try Request(["task": "Read heading", "browser_url": page, "wait_seconds": 0])
            if change {
                XCTAssertThrowsError(try runner.run(request)) {
                    XCTAssertEqual($0 as? Problem, BrowserPicker.windowChanged)
                }
            } else {
                XCTAssertEqual(try runner.run(request)["browser"] as? String, "tab_reused")
            }
            XCTAssertEqual(fake.count, change ? 0 : 1)
            XCTAssertEqual(runner.ledger.tickets.count, fake.count)
        }
    }

    private func reply(error: Int32 = 0, value: String? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(int32: error), forKeyword: AEKeyword(keyErrorNumber))
        if let value {
            event.setParam(NSAppleEventDescriptor(string: value), forKeyword: AEKeyword(keyDirectObject))
        }
        return event
    }

    func testChromeTimeoutRetriesOneReadForTheWholeSelection() throws {
        let events = ChromeEvents()
        var attempts = 0
        let result = try events.perform(read: true) {
            attempts += 1
            if attempts == 1 { throw NSError(domain: NSOSStatusErrorDomain, code: errAETimeout) }
            return reply(value: "original-tab")
        }
        XCTAssertEqual(result?.stringValue, "original-tab")
        XCTAssertEqual(attempts, 2)
        XCTAssertThrowsError(
            try events.perform(read: true) {
                attempts += 1
                return reply(error: Int32(errAETimeout))
            }
        ) { XCTAssertEqual($0 as? Problem, BrowserPicker.readTimeout) }
        XCTAssertEqual(attempts, 3)
    }

    func testChromeEventsNeverReplayWritesOrRetryMissingObjectsInPlace() {
        for (read, code, expected) in [
            (false, errAETimeout, BrowserPicker.selectionFailed),
            (true, errAENoSuchObject, BrowserPicker.objectGone),
            (true, errAEEventNotPermitted, BrowserPicker.unreadable),
            (true, 0, BrowserPicker.unreadable),
        ] {
            var attempts = 0
            XCTAssertThrowsError(
                try ChromeEvents().perform(read: read) {
                    attempts += 1
                    return reply(error: Int32(code))
                }
            ) { XCTAssertEqual($0 as? Problem, expected) }
            XCTAssertEqual(attempts, 1)
            XCTAssertEqual(expected.output["sent"] as? Bool, false)
        }
        XCTAssertEqual(BrowserPicker.missing.output["sent"] as? Bool, false)
        XCTAssertNil(Problem("receipt_error", "").output["sent"])
    }

    func testReceiptCanNavigateDuringPreflightButNeverChangeOriginOrTab() throws {
        let pin = try XCTUnwrap(ChromeTab(process: .init(pid: 7, launch: 12), id: "42", address: page))
        let next = "https://EXAMPLE.TEST:443/detail?team=b#result"
        let follow = ChromeGuard.follow(pin)
        try follow.check(id: "42", value: next)
        for address in [
            "https://elsewhere.test/", "https://example.test:8443/", "http://example.test/", "about:blank",
        ] {
            XCTAssertThrowsError(try follow.check(id: "42", value: address)) {
                XCTAssertEqual($0 as? Problem, BrowserPicker.originChanged)
            }
        }
        XCTAssertThrowsError(try follow.check(id: "43", value: page)) {
            XCTAssertEqual($0 as? Problem, BrowserPicker.tabChanged)
        }
        for rule in [ChromeGuard.exact(.url(page)), .exact(.title("List")), .unchanged(page)] {
            XCTAssertThrowsError(try rule.check(id: "42", value: next)) {
                XCTAssertEqual($0 as? Problem, BrowserPicker.targetChanged)
            }
        }
    }

    func testOneFreshLookupIsSharedAndNeverHidesChangedTargets() throws {
        let recovery = ChromeRecovery()
        var attempts = 0
        try recovery.read {
            attempts += 1
            if attempts == 1 { throw BrowserPicker.objectGone }
        }
        XCTAssertThrowsError(
            try recovery.read {
                attempts += 1
                throw BrowserPicker.objectGone
            }
        ) { XCTAssertEqual($0 as? Problem, BrowserPicker.objectGone) }
        XCTAssertEqual(attempts, 3)
        for issue in [
            BrowserPicker.windowChanged, BrowserPicker.tabChanged, BrowserPicker.originChanged,
            BrowserPicker.targetChanged, BrowserPicker.selectionFailed, BrowserPicker.readTimeout,
        ] {
            var calls = 0
            XCTAssertThrowsError(
                try ChromeRecovery().read {
                    calls += 1
                    throw issue
                }
            ) { XCTAssertEqual($0 as? Problem, issue) }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(issue.output["sent"] as? Bool, false)
        }
    }

    func testLastCheckAfterMissingObjectOnlyCommitsOnceOnConfirmedIdentity() throws {
        for failure in [
            nil, BrowserPicker.tabChanged, BrowserPicker.windowChanged, BrowserPicker.objectGone,
            BrowserPicker.originChanged, BrowserPicker.targetChanged,
        ] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let fake = Fake()
            let recovery = ChromeRecovery()
            let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
            var composing = false
            var attempts = 0
            var selections = 0
            fake.beforeCommit = { composing = true }
            fake.selectBrowser = { _ in
                selections += 1
                return BrowserSelection(outcome: .tab, app: nil) {
                    guard composing else { return true }
                    return try recovery.read {
                        attempts += 1
                        if attempts == 1 { throw BrowserPicker.objectGone }
                        if let failure { throw failure }
                        return true
                    }
                }
            }
            let request = try Request(["task": "Read heading", "browser_url": page, "wait_seconds": 0])
            if let failure {
                XCTAssertThrowsError(try runner.run(request)) { XCTAssertEqual($0 as? Problem, failure) }
                XCTAssertEqual(failure.output["sent"] as? Bool, false)
            } else {
                _ = try runner.run(request)
            }
            XCTAssertEqual(attempts, 2)
            XCTAssertEqual(selections, 1)
            XCTAssertEqual(fake.count, failure == nil ? 1 : 0)
            XCTAssertEqual(runner.ledger.tickets.count, fake.count)
        }
    }

    func testChromeTimeoutAtFinalCheckNeverSubmitsOrCreatesReceipt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let events = ChromeEvents()
        var composing = false
        var attempts = 0
        fake.beforeCommit = { composing = true }
        fake.selectBrowser = { _ in
            BrowserSelection(outcome: .tab, app: nil) {
                if !composing { return true }
                _ = try events.perform(read: true) {
                    attempts += 1
                    return self.reply(error: Int32(errAETimeout))
                }
                return true
            }
        }
        let request = try Request(["task": "Read heading", "browser_url": page, "wait_seconds": 0])
        XCTAssertThrowsError(try runner.run(request)) {
            XCTAssertEqual($0 as? Problem, BrowserPicker.readTimeout)
        }
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(fake.count, 0)
        XCTAssertTrue(runner.ledger.tickets.isEmpty)
    }

    func testChromeIdentitySurvivesOnlySameOriginNavigationInOneProcessAndTab() throws {
        func anchor(_ url: String, id: String = "9", launch: UInt64 = 42) -> ChromeTab? {
            ChromeTab(process: .init(pid: 1, launch: launch), id: id, address: url)
        }
        let tab = try XCTUnwrap(anchor(page))
        XCTAssertEqual(tab, anchor("https://EXAMPLE.TEST:443/list?filter=all#row"))
        XCTAssertNotEqual(tab, anchor(page, id: "10"))
        XCTAssertNotEqual(tab, anchor(page, launch: 43))
        for other in [
            "http://example.test/", "https://example.test:8443/", "https://example.test.evil/",
            "https://sub.example.test/", "https://example.test@evil.test/",
        ] { XCTAssertNotEqual(tab, anchor(other)) }
        XCTAssertNil(anchor("chrome://settings"))
    }

    func testFollowSelectorIsStrictLocalAndPartOfStepIdentity() throws {
        let id = String(repeating: "a", count: 32)
        let input = try Request(CLI.arguments(["--browser-from", id, "Read the heading"]))
        XCTAssertEqual(input.browser?.bundle, BrowserIntent.chrome)
        XCTAssertEqual(input.browser?.from, id)
        XCTAssertTrue(try XCTUnwrap(input.browser).required)
        XCTAssertFalse(input.prompt(marker: "M").contains(id))
        XCTAssertFalse(input.prompt(marker: "M").contains("one new tab"))
        let other = try Request(["task": input.task, "browser_from": String(repeating: "b", count: 32)])
        XCTAssertNotEqual(input.fingerprint, other.fingerprint)
        for extra in [
            ["browser_url": page], ["browser_title": "Title"], ["reuse_browser": false],
            ["focus_app": BrowserIntent.safari], ["browser_from": "last"],
        ] as [Object] {
            var args: Object = ["task": "Read", "browser_from": id]
            args.merge(extra) { _, new in new }
            XCTAssertThrowsError(try Request(args))
        }
    }

    func testFollowUsesOnlySuccessfulSameClientReceiptsAndDoesNotLeakTheSelector() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        var runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let tab = try XCTUnwrap(ChromeTab(process: .init(pid: 1, launch: 42), id: "local-tab", address: page))
        runner.beginJourney = { _, _ in ChromeJourney(inventory: nil, destination: nil, acting: false) }
        runner.completeJourney = { _, _ in ChromeLanding(.sameTab, tab) }
        fake.afterCommit = { [unowned fake] in
            fake.floor += 1
            fake.nativeID = fake.floor
        }
        fake.selectBrowser = { intent in
            if intent.from != nil { XCTAssertEqual(intent.pinned, tab) }
            return BrowserSelection(outcome: .tab, app: nil, chrome: .selected(tab), valid: { true })
        }
        let pending = try runner.run(Request(["task": "Read", "browser_url": page, "wait_seconds": 0]))
        XCTAssertNil(pending["browser_from"])
        let id = try XCTUnwrap(pending["id"] as? String)
        XCTAssertThrowsError(try runner.ledger.continuation(id, scope: digest(Request.clientScope)))
        fake.mode = "done"
        let result = try runner.result(id: id, wait: 0)
        XCTAssertEqual(result["browser_from"] as? String, id)
        let args: Object = ["task": "Read heading", "browser_from": id]
        XCTAssertThrowsError(try runner.run(Request(args, scope: "other-client"))) {
            XCTAssertEqual($0 as? Problem, BrowserPicker.referenceUnavailable)
        }
        XCTAssertEqual(fake.count, 1)
        let next = try runner.run(Request(args))
        XCTAssertEqual(next["browser_from"] as? String, next["id"] as? String)
        XCTAssertFalse(fake.text.contains(id))
        XCTAssertTrue(fake.text.contains("Stay in this tab"))
        XCTAssertEqual(try runner.run(Request(args))["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 2)
        fake.reply = "ASK Which row?"
        let ask = try runner.run(Request(["task": "Inspect row", "browser_from": id]))
        XCTAssertNil(ask["browser_from"])
        XCTAssertThrowsError(try runner.run(Request(["task": "Read", "browser_from": ask["id"]!])))
        let saved = try String(contentsOf: dir.appendingPathComponent("receipts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("example.test"))
        XCTAssertFalse(saved.contains("local-tab"))
    }

    func testMatchingDoesNotConfuseOriginsOrDifferentPages() throws {
        let canonical = try XCTUnwrap(BrowserTarget.address("HTTPS://EXAMPLE.TEST:443/build/4?team=a#preview"))
        XCTAssertEqual(canonical, page)
        let target = BrowserTarget.url(canonical)
        XCTAssertTrue(target.matches(page))
        for different in [
            "https://example.test.attacker.invalid/build/4?team=a#preview",
            "https://example.test@attacker.invalid/build/4?team=a#preview",
            "https://example.test:444/build/4?team=a#preview",
            "http://example.test/build/4?team=a#preview",
            "https://example.test/build/43?team=a#preview",
            "https://example.test/Build/4?team=a#preview",
            "https://example.test/build/4?team=b#preview",
            "https://example.test/build/4?team=a#settings",
        ] { XCTAssertFalse(target.matches(different), different) }
        XCTAssertEqual(BrowserTarget.address("http://localhost:80"), "http://localhost/")
        XCTAssertEqual(BrowserTarget.address("https://example.test/页面"), "https://example.test/%E9%A1%B5%E9%9D%A2")
        XCTAssertFalse(BrowserTarget.title("Reports").matches("Reporting"))
    }

    func testAutomaticBrowserRequestsAndLocalSelectors() throws {
        let request = try Request(["task": "Open \(page) in Chrome.", "mode": "act"])
        XCTAssertEqual(request.browser?.target, .url(page))
        XCTAssertEqual(request.browser?.required, false)
        XCTAssertEqual(request.browser?.bundle, "com.google.Chrome")
        let inspect = try Request(["task": "用Chrome查看 \(page)"])
        XCTAssertEqual(inspect.browser?.target, .url(page))
        XCTAssertTrue(try XCTUnwrap(inspect.browser).required)
        XCTAssertEqual(try Request(["task": "在Safari里检查登录按钮"]).browser?.bundle, "com.apple.Safari")
        let generic = try Request(["task": "Read", "focus_app": "com.google.Chrome"])
        XCTAssertNotNil(generic.browser)
        XCTAssertNil(generic.browser?.target)
        let multiple = try Request(["task": "In Chrome compare \(page) to https://example.test/other"])
        XCTAssertNil(multiple.browser?.target)
        XCTAssertNil(try Request(["task": "Review a Swift file"]).browser)
        XCTAssertNil(try Request(["task": "Copy the URL \(page)", "focus_app": "local.Editor"]).browser)
        XCTAssertNil(try Request(["task": "Start a new Chrome window", "reuse_browser": false]).browser)
        let selected = try Request(CLI.arguments(["--browser-url", page, "Read the error code"]))
        XCTAssertEqual(selected.browser?.target, .url(page))
        XCTAssertTrue(try XCTUnwrap(selected.browser).required)
        let title = try Request(CLI.arguments(["--browser-title", "Hidden Lab", "Inspect"]))
        XCTAssertEqual(title.browser?.target, .title("Hidden Lab"))
        XCTAssertFalse(title.prompt(marker: "M").contains("Hidden Lab"))
        XCTAssertFalse(selected.prompt(marker: "M").contains("example.test"))
        XCTAssertNotNil(try Request(CLI.arguments(["--reuse-browser", "Read"])).browser)
        XCTAssertNil(try Request(CLI.arguments(["--no-browser-reuse", "Use Chrome"])).browser)
    }

    func testBrowserNamesInsideURLsDoNotSelectApps() throws {
        let url = "https://browser.example.test/safari"
        let visit = try XCTUnwrap(Request(["task": "Open \(url)"]).browser)
        XCTAssertNil(visit.bundle)
        XCTAssertEqual(visit.target, .url(url))
        XCTAssertEqual(try Request(["task": "用 Chrome 查看 \(url)"]).browser?.bundle, BrowserIntent.chrome)
        XCTAssertNil(try Request(["task": "Copy this link \(url)"]).browser)
    }

    func testUnsafeOrConflictingSelectorsAreRejected() {
        for url in [
            "file:///tmp/items", "chrome://history", "javascript:example", "https://example.test/a b",
            "https://user:password@example.test/", "https://", "http://test:80000/",
            "http://host\\@test/", "http://test/\n", "example.test", " https://example.test",
        ] {
            XCTAssertThrowsError(try Request(["task": "Read", "browser_url": url]), url)
        }
        for input in [
            ["browser_title": "Hello", "browser_url": page], ["browser_title": ""],
            ["browser_title": "A", "reuse_browser": false], ["reuse_browser": 1],
            ["browser_url": page, "focus_app": "local.Editor"],
        ] as [Object] {
            XCTAssertThrowsError(try Request(input.merging(["task": "Read"]) { a, _ in a }))
        }
        XCTAssertThrowsError(try CLI.arguments(["--reuse-browser", "--no-browser-reuse", "Read"]))
        XCTAssertThrowsError(try CLI.invoke("result", ["--browser-url", page, "id"]))
    }

    func testPreferSelectedMatchAndStopOnUnresolvedAmbiguity() throws {
        XCTAssertEqual(try BrowserPicker.candidate([1, 2], current: 2, required: true), 2)
        XCTAssertEqual(try BrowserPicker.candidate([1], current: nil, required: true), 1)
        XCTAssertNil(try BrowserPicker.candidate([Int](), current: nil, required: false))
        XCTAssertThrowsError(try BrowserPicker.candidate([1, 2], current: nil, required: false)) {
            XCTAssertEqual($0 as? Problem, BrowserPicker.ambiguous)
        }
        XCTAssertThrowsError(try BrowserPicker.candidate([Int](), current: nil, required: true)) {
            XCTAssertEqual($0 as? Problem, BrowserPicker.missing)
        }
    }

    func testSelectedTabIsBoundBeforeSubmitAndOnlyChosenOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        var visits = 0
        fake.selectBrowser = { intent in
            visits += 1
            XCTAssertEqual(intent.target, .url(self.page))
            return BrowserSelection(outcome: .tab, app: nil, valid: { true })
        }
        let request = try Request([
            "task": "Read the code.", "key": "read-code", "browser_url": page, "wait_seconds": 0,
        ])
        let out = try runner.run(request)
        XCTAssertEqual(out["browser"] as? String, "tab_reused")
        XCTAssertTrue(fake.text.contains("already selected"))
        XCTAssertTrue(fake.text.contains("Do not open another"))
        XCTAssertFalse(fake.text.contains(page))
        XCTAssertEqual(runner.ledger.tickets.last?.promptHash, digest(fake.text))
        fake.mode = "done"
        let answer = try runner.result(args: ["key": "read-code"], defaultWait: 0)
        XCTAssertEqual(answer["browser"] as? String, "tab_reused")
        XCTAssertEqual(try runner.run(request)["reused"] as? Bool, true)
        XCTAssertThrowsError(
            try runner.run(
                Request([
                    "task": request.task, "key": "read-code", "browser_url": "https://example.test/other",
                ])))
        XCTAssertEqual(visits, 1)
        XCTAssertEqual(fake.count, 1)
        let saved = try String(contentsOf: dir.appendingPathComponent("receipts.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("example.test"))
    }

    func testChangedOrMissingTabStopsBeforeReturnAndReceipt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        var stillSelected = true
        let runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake)
        let request = try Request(["task": "Check tab", "browser_title": "Known Lab", "wait_seconds": 0])
        XCTAssertThrowsError(try runner.run(request)) { XCTAssertEqual($0 as? Problem, BrowserPicker.missing) }
        fake.selectBrowser = { _ in BrowserSelection(outcome: .tab, app: nil, valid: { stillSelected }) }
        fake.beforeCommit = { stillSelected = false }
        XCTAssertThrowsError(try runner.run(request)) { XCTAssertEqual($0 as? Problem, BrowserPicker.changed) }
        XCTAssertEqual(fake.count, 0)
        XCTAssertTrue(runner.ledger.tickets.isEmpty)
    }

    func testFallbackInstructionsAndCancellation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Fake()
        var preparations = 0
        fake.selectBrowser = { _ in
            preparations += 1
            return BrowserSelection(outcome: .window, app: nil, valid: { true })
        }
        var runner = Runner(ledger: try Ledger(root: dir), source: fake, desktop: fake, interrupted: { true })
        let request = try Request(["task": "Open \(page) in Chrome", "mode": "act", "wait_seconds": 0])
        XCTAssertThrowsError(try runner.run(request))
        XCTAssertEqual(preparations, 0)
        runner.interrupted = { false }
        XCTAssertEqual(try runner.run(request)["browser"] as? String, "window_reused")
        XCTAssertTrue(fake.text.contains("Never open a new window"))
        XCTAssertTrue(fake.text.contains("one new tab"))
        XCTAssertEqual(preparations, 1)
    }
}
