import Foundation
import XCTest

@testable import DiveTap

final class DiscoveryTests: XCTestCase {
    let process = CodexWindow.WorkProcess(pid: 555, launch: 1)
    let site = "https://terminal.example.test"
    let token = "private-" + UUID().uuidString
    var full: String { site + "/console?session=" + token + "#shell" }
    let id = String(repeating: "a", count: 32)

    func testTrustedOriginAfterClickStillBindsExactURLAndNativeTab() throws {
        let portal = try XCTUnwrap(
            ChromeTab(process: process, id: "source", address: "https://portal.example.test/"))
        let plan = ChromeJourney(
            inventory: ChromeJourney.fingerprint([portal.idHash]), destination: nil, acting: true)
        for name in ["source", "child"] {
            let tab = try XCTUnwrap(ChromeTab(process: process, id: name, address: full))
            let page = ChromePage(tab: tab, address: digest(full), ids: [portal.idHash, tab.idHash])
            let arrival = plan.resolve(.selected(portal), page)
            XCTAssertTrue(arrival.needsConfirmation)
            XCTAssertThrowsError(try arrival.verified(nil))
            for wrong in ["http://terminal.example.test", site + ":9443", site + ".evil.example.test"] {
                XCTAssertThrowsError(try arrival.verified(.origin(XCTUnwrap(ChromeTab.origin(wrong)))))
            }
            let input = try Request(
                CLI.arguments([
                    "--browser-from", id, "--browser-confirm-origin",
                    "HTTPS://TERMINAL.EXAMPLE.TEST:443/", "Read status",
                ]))
            let (pin, exact) = try arrival.verified(input.browser?.confirmation)
            XCTAssertEqual(exact, digest(full))
            let rule = ChromeGuard.follow(pin, address: exact)
            try rule.check(id: name, value: full)
            XCTAssertThrowsError(try rule.check(id: "replacement", value: full))
            XCTAssertThrowsError(
                try rule.check(id: name, value: full.replacingOccurrences(of: token, with: "changed")))
            XCTAssertThrowsError(try rule.check(id: name, value: full + "2"))
            XCTAssertFalse(input.prompt(marker: "TEST").contains("terminal.example.test"))
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(arrival), as: UTF8.self).contains(token))
            XCTAssertThrowsError(try ChromeLanding(.sameTab, tab).verified(input.browser?.confirmation))
        }
    }

    func testOriginMustBeExplicitAndNeverIncludeDynamicSessionData() throws {
        var args: Object = ["task": "Read", "browser_confirm_origin": site]
        XCTAssertThrowsError(try Request(args))
        args["browser_from"] = id
        args["browser_confirm_url"] = full
        XCTAssertThrowsError(try Request(args))
        args["browser_confirm_url"] = nil
        for invalid in [
            full, site + "/path", site + "/?", site + "#frag", "https://name@host.test",
            "https://*.example.test", "terminal.example.test", "file:///tmp", "http://host.test:99999",
        ] {
            args["browser_confirm_origin"] = invalid
            XCTAssertThrowsError(try Request(args))
        }
    }

    func testDiscoveryIsAnExplicitReadOnlyLiteral() throws {
        let request = try Request(CLI.arguments(["--browser-title-contains", "Release [17]", "Read heading"]))
        let intent = try XCTUnwrap(request.browser)
        XCTAssertTrue(intent.required)
        XCTAssertEqual(intent.bundle, BrowserIntent.chrome)
        XCTAssertTrue(intent.target?.matches("Project release [17] - QA") == true)
        XCTAssertTrue(intent.target?.matches("[17] – Staging – RELEASE") == true)
        XCTAssertFalse(intent.target?.matches("[17] – Staging") == true)
        XCTAssertFalse(intent.target?.matches("Release 1") == true)
        XCTAssertFalse(request.prompt(marker: "TEST").contains("Release [17]"))
        for change: Object in [
            ["mode": "act"], ["browser_title": "heading"], ["browser_from": id],
            ["browser_title_contains": "ab"], ["reuse_browser": false], ["focus_app": BrowserIntent.safari],
        ] {
            var args: Object = ["task": "Check heading", "browser_title_contains": "Review"]
            args.merge(change) { _, new in new }
            XCTAssertThrowsError(try Request(args))
        }
    }

    func testCandidateThroughRunnerHonorsScopeAndNeverResendsOnRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(ChromeTab(process: process, id: "s", address: "https://portal.example.test/"))
        let child = try XCTUnwrap(ChromeTab(process: process, id: "t", address: full))
        let fake = Fake()
        var runner = Runner(ledger: try Ledger(root: root), source: fake, desktop: fake)
        fake.mode = "done"
        fake.afterCommit = { [unowned fake] in
            fake.floor += 1
            fake.nativeID = fake.floor
        }
        fake.selectBrowser = { intent in
            if intent.from != nil {
                XCTAssertEqual(intent.pinned, child)
                XCTAssertEqual(intent.landingAddress, digest(self.full))
            }
            return BrowserSelection(
                outcome: .tab, app: nil, chrome: .selected(intent.pinned ?? source), valid: { true })
        }
        runner.beginJourney = { _, _ in ChromeJourney(inventory: nil, destination: nil, acting: true) }
        runner.completeJourney = { _, _ in
            fake.count == 1
                ? ChromeLanding(.newTab, child, address: digest(self.full), needsConfirmation: true)
                : ChromeLanding(.sameTab, child)
        }
        let first = try runner.run(
            Request(["task": "Open console", "browser_title": "Deployments", "mode": "act"]))
        let ref = try XCTUnwrap(first["browser_candidate"] as? String)
        XCTAssertNil(first["browser_from"])
        var next: Object = [
            "task": "Read status", "browser_from": ref, "key": "verify-console", "browser_confirm_origin": site,
        ]
        XCTAssertThrowsError(try runner.run(Request(next, scope: "other")))
        next["browser_confirm_origin"] = site + ".other"
        XCTAssertThrowsError(try runner.run(Request(next)))
        XCTAssertEqual(fake.count, 1)
        next["browser_confirm_origin"] = site
        let reply = try runner.run(Request(next))
        XCTAssertEqual(reply["browser_from"] as? String, reply["id"] as? String)
        XCTAssertEqual(try runner.run(Request(next))["reused"] as? Bool, true)
        XCTAssertEqual(fake.count, 2)
        let saved = try String(contentsOf: root.appendingPathComponent("receipts.json"), encoding: .utf8)
        for value in [site, token] {
            XCTAssertFalse((saved + fake.text + encode(first) + encode(reply)).contains(value))
        }
    }

    func testTypeAndIDFindOneRecordWithoutATitleOrAddress() throws {
        let args = try CLI.arguments([
            "--browser-resource-type", "projects", "--browser-resource-id", "483", "Observe",
        ])
        let req = try Request(args)
        let target = try XCTUnwrap(req.browser?.target)
        XCTAssertTrue(target.discovery)
        XCTAssertTrue(target.matches(site + "/org/92/projects/483/detail?foo=1"))
        for path in [
            "/projects//483", "/projects/4839", "/projects/9/483", "/jobs/483", "/?next=/projects/483",
            "/#/projects/483", "/projects/%34%38%33", "/PROJECTS/483",
        ] {
            XCTAssertFalse(target.matches(site + path))
        }
        XCTAssertFalse(req.prompt(marker: "CHECK").contains("483"))
        for change: Object in [
            ["mode": "act"], ["focus_app": BrowserIntent.safari], ["reuse_browser": false],
            ["browser_title_contains": "Title"], ["browser_url": site], ["browser_resource_type": "bad/path"],
        ] {
            XCTAssertThrowsError(try Request(args.merging(change) { _, new in new }))
        }
        XCTAssertThrowsError(try Request(["task": "Observe", "browser_resource_type": "projects"]))
        for change: Object in [["browser_resource_type": "jobs"], ["browser_resource_id": "484"]] {
            let other = try Request(args.merging(change) { _, new in new })
            XCTAssertNotEqual(req.fingerprint, other.fingerprint)
        }
    }

    func testResourceMatchesOnlyEntirePathSegmentsWithinTitleDiscovery() throws {
        let request = try Request(
            CLI.arguments(["--browser-title-contains", "Console", "--browser-resource-id", "483", "Read heading"]))
        let intent = try XCTUnwrap(request.browser)
        XCTAssertTrue(intent.matchesResource(site + "/env/483/detail"))
        for other in ["/env/4832", "/env/0483", "/env?q=/483", "/env#/483", "/env/48%33", "/env/483%2Fother"] {
            XCTAssertFalse(intent.matchesResource(site + other))
        }
        XCTAssertFalse(request.prompt(marker: "M").contains("483"))
        for change: Object in [
            ["mode": "act"], ["browser_resource_id": "env/483"], ["browser_resource_id": "483?key"],
            ["browser_from": id],
        ] {
            var args: Object = ["task": "Read", "browser_title_contains": "Console", "browser_resource_id": "483"]
            args.merge(change) { _, new in new }
            XCTAssertThrowsError(try Request(args))
        }
        XCTAssertThrowsError(try Request(["task": "Read", "browser_resource_id": "483"]))
    }
}
