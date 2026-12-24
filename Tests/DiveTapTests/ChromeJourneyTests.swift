import Foundation
import XCTest

@testable import DiveTap

final class ChromeJourneyTests: XCTestCase {
    let process = CodexWindow.WorkProcess(pid: 123, launch: 456)
    let portal = "https://portal.example.test/env/7"
    let site = "https://shell.example.test"
    let terminal = "https://shell.example.test/session/7?view=1#ready"
    var initial: ChromeTab { ChromeTab(process: process, id: "source", address: portal)! }

    func journey(_ destination: String? = nil, act: Bool = true) -> ChromeJourney {
        ChromeJourney(
            inventory: ChromeJourney.fingerprint([initial.idHash, digest("other")]),
            destination: destination.flatMap(ChromeTab.origin), acting: act)
    }

    func page(_ raw: String, _ id: String = "source", _ ids: [String] = ["other", "source"]) -> ChromePage {
        ChromePage(
            tab: ChromeTab(process: process, id: id, address: raw)!,
            address: digest(BrowserTarget.address(raw)!), ids: Set(ids.map(digest)))
    }

    func testRedirectsUseFinalSiteAndFreezeFirstFollowUp() throws {
        for url in [terminal, "http://portal.example.test/", "https://portal.example.test:9443/detail"] {
            let result = journey(url).resolve(.selected(initial), page(url))
            XCTAssertEqual(result.kind, .crossOrigin)
            XCTAssertFalse(result.needsConfirmation)
            let pin = try XCTUnwrap(result.tab)
            let rule = ChromeGuard.follow(pin, address: result.address)
            try rule.check(id: "source", value: url)
            for wrong in [portal, url + "2", "https://shell.example.test.evil.test/", "about:blank"] {
                XCTAssertThrowsError(try rule.check(id: "source", value: wrong))
            }
            XCTAssertThrowsError(try rule.check(id: "other", value: url))
            XCTAssertTrue(journey().resolve(.selected(initial), page(url)).needsConfirmation)
        }
        let back = journey().resolve(.selected(initial), page(portal + "/details"))
        XCTAssertEqual(back.kind, .sameTab)
        XCTAssertNil(back.address)
        XCTAssertEqual(back.tab, initial)
    }

    func testWindowSearchCanOnlySuggestASingleNewTab() throws {
        let start = ChromeStart.window(initial)
        let child = page(portal, "child", ["source", "other", "child"])
        let result = journey().resolve(start, child)
        XCTAssertTrue(result.needsConfirmation)
        XCTAssertThrowsError(try result.verified(nil))
        XCTAssertEqual(try result.verified(.origin(initial.originHash)).0, child.tab)
        XCTAssertNil(journey(act: false).resolve(start, child).tab)
        XCTAssertNil(journey().resolve(start, page(terminal)).tab)
        XCTAssertNil(journey().resolve(start, page(portal, "other")).tab)
        XCTAssertNil(journey().resolve(start, page(portal, "child", ["source", "other", "child", "extra"])).tab)
        XCTAssertNil(ChromeJourney(inventory: nil, destination: nil, acting: true).resolve(start, child).tab)
    }

    func testUniqueNewTabMustBeForegroundAndOnlyChange() {
        let start = ChromeStart.selected(initial)
        for url in [portal, terminal] {
            let child = page(url, "child", ["source", "other", "child"])
            let result = journey(url).resolve(start, child)
            XCTAssertEqual(result.kind, .newTab)
            XCTAssertEqual(result.tab, child.tab)
            XCTAssertEqual(result.address, digest(url))
            XCTAssertFalse(result.needsConfirmation)
            XCTAssertTrue(journey().resolve(start, child).needsConfirmation)
            XCTAssertNil(journey(url, act: false).resolve(start, child).tab)
            XCTAssertNil(journey(url).resolve(.window(initial), child).tab)
        }
        for changed in [
            page(terminal, "other"), page(terminal, "child", ["child", "source"]),
            page(terminal, "child", ["other", "child"]),
            page(terminal, "source", ["source", "other", "background"]),
            page(terminal, "child", ["source", "other", "child", "second"]),
            page(terminal, "child", ["source", "other", "swap", "child"]),
        ] {
            let result = journey(site).resolve(start, changed)
            XCTAssertNil(result.tab)
            XCTAssertEqual(result.kind, .ambiguous)
        }
    }

    func testRejectsUnexpectedSiteMissingInventoryAndRestart() {
        let start = ChromeStart.selected(initial)
        let plan = journey(site)
        for url in [portal, "https://login.example.test/", site + ":8443/", "http://shell.example.test/"] {
            XCTAssertEqual(plan.resolve(start, page(url)).kind, .unexpected)
            XCTAssertNil(plan.resolve(start, page(url)).tab)
        }
        let other = ChromeTab(process: .init(pid: process.pid, launch: 457), id: "source", address: terminal)!
        XCTAssertNil(plan.resolve(start, .init(tab: other, address: digest(terminal), ids: page(terminal).ids)).tab)
        XCTAssertNil(plan.resolve(start, .init(tab: initial, address: digest(portal), ids: nil)).tab)
        let old = ChromeJourney(inventory: nil, destination: nil, acting: false)
        XCTAssertNil(old.resolve(start, page(terminal)).tab)
        XCTAssertNil(old.resolve(start, page(portal, "other")).tab)
        XCTAssertEqual(old.resolve(start, page(portal)).tab, initial)
        XCTAssertNil(old.resolve(.visit(process, addressHash: digest(portal)), page(terminal)).tab)
    }

    func testWaitForBlankAndIntermediateLoginToSettle() {
        let final = page(terminal)
        var samples: [ChromePage?] = [
            nil, page("https://auth.example.test/"), page("https://auth.example.test/"), nil, final, final,
        ]
        let result = ChromeStart.settle(expected: final.tab.originHash) {
            samples.isEmpty ? nil : samples.removeFirst()
        }
        XCTAssertEqual(result, final)
        XCTAssertTrue(samples.isEmpty)
    }

    func testChangingLandingAssertionCannotReplayNavigation() throws {
        let original: Object = ["task": "Open terminal", "mode": "act", "browser_url": portal]
        func request(_ value: String) throws -> Request {
            var args = original
            args["browser_destination_origin"] = value
            return try Request(args)
        }
        let first = try request(site)
        let cli = try Request(
            CLI.arguments([
                "--act", "--browser-url", portal, "--browser-destination-origin",
                "HTTPS://SHELL.EXAMPLE.TEST:443/", "Open terminal",
            ]))
        XCTAssertEqual(first.fingerprint, cli.fingerprint)
        XCTAssertEqual(first.browser?.bundle, BrowserIntent.chrome)
        XCTAssertEqual(first.fingerprint, try Request(original).fingerprint)
        XCTAssertEqual(first.fingerprint, try request(site + ":8443").fingerprint)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = try Ledger(root: root)
        let now = Date().timeIntervalSince1970
        try ledger.save(Ticket(first, source: Fake(), evidence: nil, time: now))
        XCTAssertThrowsError(try ledger.previous(request(site + ":8443"), now: now)) {
            XCTAssertEqual(($0 as? Problem)?.code, "check_conflict")
        }
        XCTAssertFalse(first.prompt(marker: "M").contains("example.test"))
        for invalid in ["file:///tmp", "https://usr@host.test", site + "?secret", site + "/foo", site + "#x", "*"] {
            XCTAssertThrowsError(try request(invalid))
        }
        for change: Object in [
            ["mode": "observe"], ["focus_app": BrowserIntent.safari], ["browser_confirm_url": terminal],
        ] {
            var args = original
            args["browser_destination_origin"] = site
            args.merge(change) { _, new in new }
            XCTAssertThrowsError(try Request(args))
        }
        XCTAssertThrowsError(
            try Request(["task": "Open terminal", "mode": "act", "browser_destination_origin": site]))
    }

    func testAsyncConfirmationIsScopedExactAndNeverReplaysNavigation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = Fake()
        let final = page(terminal, "child", ["source", "other", "child"])
        var runner = Runner(ledger: try Ledger(root: root), source: fake, desktop: fake)
        fake.selectBrowser = { intent in
            if intent.from != nil {
                XCTAssertEqual(intent.pinned, final.tab)
                XCTAssertEqual(intent.landingAddress, final.address)
            }
            return BrowserSelection(
                outcome: .tab, app: nil, chrome: .selected(intent.pinned ?? self.initial), valid: { true })
        }
        fake.afterCommit = { [unowned fake] in
            fake.floor += 1
            fake.nativeID = fake.floor
        }
        runner.beginJourney = { _, _ in self.journey() }
        var reads = 0
        runner.completeJourney = { start, plan in
            reads += 1
            return plan.resolve(start, final)
        }
        let request = try Request([
            "task": "Open terminal", "mode": "act", "browser_url": portal, "wait_seconds": 0,
        ])
        let pending = try runner.run(request)
        XCTAssertNil(pending["browser_from"])
        XCTAssertEqual(reads, 0)
        fake.mode = "done"
        let id = try XCTUnwrap(pending["id"] as? String)
        let answer = try runner.result(id: id, wait: 0)
        XCTAssertEqual(answer["browser_candidate"] as? String, id)
        XCTAssertNil(answer["browser_from"])
        XCTAssertEqual(answer["status"] as? String, "reported")
        XCTAssertNil(answer["sent"])
        XCTAssertEqual(try runner.run(request)["browser_candidate"] as? String, id)
        XCTAssertEqual(reads, 1)
        var next: Object = ["task": "Read status", "browser_from": id]
        XCTAssertThrowsError(try runner.run(Request(next)))
        next["browser_confirm_url"] = terminal + "x"
        XCTAssertThrowsError(try runner.run(Request(next)))
        next["browser_confirm_url"] = terminal
        XCTAssertThrowsError(try runner.run(Request(next, scope: "another")))
        XCTAssertEqual(fake.count, 1)
        _ = try runner.run(Request(next))
        XCTAssertEqual(fake.count, 2)
        XCTAssertFalse(fake.text.contains("example.test"))
        let raw = try String(contentsOf: root.appendingPathComponent("receipts.json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("example.test"))
        XCTAssertFalse(raw.contains("child"))
    }

    func testOnlyConfirmedLandingCanChangeTheTabUsedForFocusReturn() throws {
        for scenario in ["new", "changed", "wrong", "stale", "newer"] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let fake = Fake()
            let clock = Date().timeIntervalSince1970
            var runner = Runner(ledger: try Ledger(root: root), source: fake, desktop: fake, now: { clock })
            let final = page(terminal, "child", ["source", "other", "child"])
            let reading = ChromePosition(window: digest("reading"), tab: digest("book"))
            runner.returnTarget = CodexWindow(
                pid: process.pid, launch: process.launch, number: 10,
                work: process, external: true, chromeOrigin: reading, workTabHash: initial.idHash)
            var returns = [String]()
            runner.restore = { target, _ in
                XCTAssertEqual(target.chromeOrigin, reading)
                returns.append(target.workTabHash ?? "")
                return "restored"
            }
            fake.selectBrowser = { _ in
                BrowserSelection(outcome: .tab, app: nil, chrome: .selected(self.initial), valid: { true })
            }
            runner.beginJourney = { _, _ in self.journey(self.site) }
            var reads = 0
            runner.completeJourney = { start, journey in
                reads += 1
                if scenario == "changed" { fake.floor += 1 }
                return journey.resolve(start, scenario == "wrong" ? self.page(self.portal) : final)
            }
            let request = try Request([
                "task": "Open terminal", "mode": "act", "browser_url": portal,
                "browser_destination_origin": site, "wait_seconds": 0, "return_to_codex": true,
            ])
            let pending = try runner.run(request)
            let id = try XCTUnwrap(pending["id"] as? String)
            fake.mode = "done"
            fake.floor = fake.nativeID + (scenario == "newer" ? 1 : 0)
            if scenario == "stale" { runner.now = { clock + 130 } }
            let answer = try runner.result(id: id, wait: 0)
            XCTAssertEqual(answer["status"] as? String, "reported")
            XCTAssertNil(answer["sent"])
            XCTAssertNil(answer["browser_candidate"])
            if scenario == "new" {
                XCTAssertEqual(answer["browser_from"] as? String, id)
                XCTAssertEqual(returns, [final.tab.idHash])
                let (pin, address) = try runner.ledger.continuation(id, scope: request.scopeHash)
                XCTAssertEqual(pin, final.tab)
                XCTAssertEqual(address, final.address)
            } else {
                XCTAssertNil(answer["browser_from"])
                XCTAssertFalse(returns.contains(final.tab.idHash))
                XCTAssertThrowsError(try runner.ledger.continuation(id, scope: request.scopeHash))
            }
            _ = try runner.result(id: id, wait: 0)
            XCTAssertEqual(reads, ["stale", "newer"].contains(scenario) ? 0 : 1)
            XCTAssertLessThanOrEqual(returns.count, 1)
            XCTAssertEqual(fake.count, 1)
        }
    }
}
