import Foundation
import XCTest

@testable import DiveTap

final class BrowserTests: XCTestCase {
    private let page = "https://example.test/build/4?team=a#preview"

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
