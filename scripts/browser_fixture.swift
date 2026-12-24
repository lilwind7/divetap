import AppKit
import ApplicationServices

/// Built separately from the installed CLI. Pin every browser lookup to the
/// disposable Chrome child even when the user has a separate Chrome running.
@main
enum BrowserFixture {
    static func main() {
        do { try run() } catch {
            let code = (error as? Problem)?.code ?? "test_failed"
            FileHandle.standardError.write(Data("Browser fixture failed (\(code)).\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let args = CommandLine.arguments
        guard [4, 6].contains(args.count), let pid = pid_t(args[2]),
            let app = NSRunningApplication(processIdentifier: pid),
            app.bundleIdentifier == BrowserIntent.chrome,
            args[3].matches(#"\Ahttp://127\.0\.0\.1:[0-9]+/[0-9a-f]+\z"#)
        else { throw BrowserPicker.unavailable }
        let base = args[3]
        let landing = args.count == 6 ? args[4] : nil
        let flow = args.count == 6 ? args[5] : ""
        if let landing {
            guard
                landing.matches(
                    #"\Ahttp://(?:127\.0\.0\.1|localhost):[0-9]+/[0-9a-f]+/target(?:#session=[0-9a-f]+)?\z"#),
                ["redirect", "new", "popup", "double", "wrong", "unknown"].contains(flow)
            else { throw BrowserPicker.unavailable }
        }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.3)
        func layout(arrived: Bool = false) throws {
            if arrived {
                // After a focus return AX can still list auxiliary windows.
                // Check Chrome's actual tabs and exact loopback URL instead.
                guard let landing, let chrome = ChromeTabs(app) else { throw BrowserPicker.unavailable }
                let generation = CodexWindow.WorkProcess(pid: pid, launch: try MacDesktop().startTime(pid))
                let counts = flow == "popup" ? [1, 2, 2] : flow == "redirect" ? [2, 2] : [2, 3]
                let ready = until(1.5) {
                    guard let layout = try? chrome.tabLayout(), layout.counts == counts,
                        let active = try? chrome.activeTab(generation)
                    else { return false }
                    return active.1 == digest(landing) && layout.ids.contains(active.0.idHash)
                }
                try require(ready, "landing_layout")
                return
            }
            guard !app.isTerminated, let windows = root.read("Windows") as? [AX], windows.count == 2
            else { throw Problem("unexpected_windows", "") }
            for window in windows {
                guard window.string("Document")?.hasPrefix(base + "/") == true,
                    try BrowserPicker.tabButtons(window, deadline: clockNow() + 1).count == 2
                else { throw Problem("unexpected_tabs", "") }
            }
        }
        func current() -> String? {
            (root.element("FocusedWindow") ?? root.element("MainWindow"))?.string("Document")
        }
        func require(_ expected: Bool, _ code: String) throws {
            guard expected else { throw Problem(code, "") }
        }
        let address = BrowserTarget.url(base + "/target")
        let label = BrowserTarget.title("DiveTap Review")
        try layout(arrived: args[1] == "arrived")
        if args[1] == "arrived" { return }
        if args[1] == "mcp" {
            let desktop = MacDesktop(browserResolver: { intent, _ in
                try layout(arrived: landing != nil && intent.pinned != nil)
                guard intent.bundle == BrowserIntent.chrome,
                    intent.target == address || intent.target == label || intent.pinned != nil
                else { throw BrowserPicker.unavailable }
                return app
            })
            MCPServer(desktop: desktop).serve()
            return
        }
        if args[1] == "verify" || args[1] == "detail" {
            try require(current() == base + (args[1] == "detail" ? "/detail" : "/target"), "wrong_active_tab")
            return
        }
        guard ["check", "follow", "hide", "transition"].contains(args[1]) else { throw BrowserPicker.unavailable }
        let start = Date().timeIntervalSince1970
        // The harness launched Chrome *before* this process. Restore its
        // signed Codex host explicitly after manipulating the disposable PID.
        var origin = CodexWindow.host().flatMap { CodexWindow.identify($0)?.0 }
        if let launch = try? MacDesktop().startTime(pid) {
            origin?.work = .init(pid: pid, launch: launch)
        }
        func select(_ target: BrowserTarget?, strict: Bool = true, ax: Bool = false) throws -> BrowserSelection {
            let intent = BrowserIntent(bundle: BrowserIntent.chrome, target: target, required: strict)
            return try BrowserPicker.select(intent, in: app, accessibilityOnly: ax)
        }
        if args[1] == "transition", let landing {
            defer { if let origin { _ = origin.restore(since: start) } }
            var portal: ChromeTab?
            if flow == "unknown" {
                // Partial title lookup may only observe, even when another match is active.
                let query = try Request(["task": "Read the review heading", "browser_title_contains": "reView"])
                guard let intent = query.browser else { throw BrowserPicker.missing }
                let observed = try BrowserPicker.select(intent, in: app)
                try observed.confirm()
                guard case .selected(let tab) = observed.chrome else { throw BrowserPicker.unavailable }
                portal = tab
                try require(current() == base + "/target", "wrong_discovery")
                let distinct = try Request([
                    "task": "Observe", "browser_title_contains": "DiveTap", "browser_resource_id": "right",
                ])
                let match = try BrowserPicker.select(distinct.browser!, in: app)
                try match.confirm()
                try require(current() == base + "/right", "wrong_resource")
                let typed = try Request([
                    "task": "Observe", "browser_resource_type": String(base.split(separator: "/").last!),
                    "browser_resource_id": "other",
                ])
                let record = try BrowserPicker.select(typed.browser!, in: app)
                try record.confirm()
                try require(current() == base + "/other", "wrong_record")
                let multiple = try Request(["task": "Check", "browser_title_contains": "DiveTap"])
                do {
                    _ = try BrowserPicker.select(multiple.browser!, in: app)
                    throw Problem("ambiguous_fragment_selected", "")
                } catch let error as Problem where error == BrowserPicker.ambiguous {}
            }
            print("transition: select portal")
            var args: Object = ["task": "Open terminal", "mode": "act"]
            if portal != nil {
                args["browser_from"] = String(repeating: "b", count: 32)
            } else {
                args["browser_url"] = base + "/target"
                args["browser_destination_origin"] =
                    URL(string: "/", relativeTo: URL(string: flow == "wrong" ? base : landing))!.absoluteString
            }
            let action = try Request(args)
            guard var entry = action.browser else { throw BrowserPicker.missing }
            entry.pinned = portal
            let first = try BrowserPicker.select(entry, in: app)
            guard let start = first.chrome else { throw BrowserPicker.unavailable }
            let before = start.begin(action)
            print("transition: confirm portal")
            try first.confirm()
            let signal = try Data(contentsOf: URL(string: base + "/advance")!)
            try require(String(decoding: signal, as: UTF8.self) == "ready", "navigation_timeout")
            let result = start.completed(before)
            if flow == "double" || flow == "wrong" {
                try require(
                    result.tab == nil && result.kind == (flow == "double" ? .ambiguous : .unexpected),
                    "unsafe_landing")
                return
            }
            try require(
                result.kind == (flow == "redirect" ? .crossOrigin : .newTab), "transition_" + result.kind.rawValue)
            try require(result.needsConfirmation == (flow == "unknown"), "confirmation")
            try require(result.address == digest(landing), "wrong_landing")
            try layout(arrived: true)
            print("transition: switch away")
            _ = try select(.url(base + "/right"))
            var nextArgs: Object = [
                "task": "Read terminal status", "browser_from": String(repeating: "a", count: 32),
            ]
            if flow == "unknown" {
                do {
                    _ = try result.verified(.origin(ChromeTab.origin(base)!))
                    throw Problem("wrong_origin_accepted", "")
                } catch let error as Problem where error == BrowserPicker.targetChanged {}
                nextArgs["browser_confirm_origin"] =
                    URL(string: "/", relativeTo: URL(string: landing))!.absoluteString
            }
            guard var intent = try Request(nextArgs).browser else { throw BrowserPicker.missing }
            (intent.pinned, intent.landingAddress) = try result.verified(intent.confirmation)
            print("transition: follow landing")
            let next = try BrowserPicker.select(intent, in: app)
            print("transition: confirm landing")
            try next.confirm()
            try require(current() == landing, "wrong_follow")
            try layout(arrived: true)
            return
        }
        if args[1] == "follow" || args[1] == "hide" {
            defer { if let origin { _ = origin.restore(since: start) } }
            func hideTab() throws {
                _ = try select(.url(base + "/left"))
                _ = try select(.url(base + "/right"))
                try require(current() == base + "/right", "wrong_window")
            }
            if args[1] == "hide" {
                try hideTab()
                return
            }
            guard ChromeTabs(app) != nil else { throw BrowserPicker.unavailable }
            let first = try select(address)
            guard case .selected(let anchor) = first.chrome else { throw BrowserPicker.missing }
            let window = try select(nil, strict: false)
            let probe = ChromeJourney(inventory: nil, destination: nil, acting: false)
            try require(window.chrome?.completed(probe).tab == anchor, "wrong_window_anchor")
            let visit = ChromeStart.visit(anchor.process, addressHash: digest(base + "/target"))
            try require(visit.completed(probe).tab == anchor, "wrong_visit_anchor")
            let follow = BrowserIntent(bundle: BrowserIntent.chrome, target: nil, required: true, pinned: anchor)
            guard let missing = ChromeTab(process: anchor.process, id: "missing", address: base + "/target")
            else { throw BrowserPicker.unavailable }
            var stale = follow
            stale.pinned = missing
            for (intent, ax) in [(follow, true), (stale, false)] {
                do {
                    _ = try BrowserPicker.select(intent, in: app, accessibilityOnly: ax)
                    throw Problem("unsafe_fallback", "")
                } catch let error as Problem where error == BrowserPicker.expired {}
            }
            for path in ["/detail", "/target"] {
                // The page navigates *after* selection, while a draft would
                // normally be prepared. Follow the receipt, not a stale URL.
                let pending = try BrowserPicker.select(follow, in: app)
                let strict = try select(.url(base + (path == "/detail" ? "/target" : "/detail")))
                let signal = try Data(contentsOf: URL(string: base + "/advance")!)
                try require(String(decoding: signal, as: UTF8.self) == path, "page_not_ready")
                try require(until(2) { current() == base + path }, "navigation_not_visible")
                try pending.confirm()
                do {
                    try strict.confirm()
                    throw Problem("strict_target_drift", "")
                } catch let error as Problem where error == BrowserPicker.targetChanged {}
                try hideTab()
                let found = try BrowserPicker.select(follow, in: app)
                try require(until(2) { current() == base + path }, "wrong_follow_up")
                try require(found.outcome == .tab && found.valid(), "lost_tab")
                try layout()
                if path == "/detail" {
                    try require(visit.completed(probe).tab == nil, "stale_visit")
                    do {
                        _ = try select(address)
                        throw Problem("stale_url_accepted", "")
                    } catch let error as Problem where error == BrowserPicker.missing {}
                }
            }
            print(encode(["follow": true, "layout": "intact"]))
            return
        }

        // Locate another window, then a background tab without Automation.
        let first = try select(.url(base + "/left"), ax: true)
        try require(current() == base + "/left", "wrong_window")
        let second = try select(label, ax: true)
        try require(current() == base + "/target", "wrong_title")
        try require(!first.valid() && second.valid(), "stale_tab_not_detected")
        _ = try select(.url(base + "/right"), ax: true)
        let automation = ChromeTabs(app) != nil
        if var chrome = ChromeTabs(app) {
            // Exercise the same natural-language visit as a first handoff.
            // Only the first read times out. The rest goes to the disposable PID.
            let deliver = chrome.deliver
            var reads = 0
            var writes = 0
            var loseObject = false
            chrome.deliver = { event in
                if event.eventID == AEEventID(kAEGetData) {
                    reads += 1
                    if reads == 1 { throw NSError(domain: NSOSStatusErrorDomain, code: errAETimeout) }
                    if loseObject {
                        loseObject = false
                        throw NSError(domain: NSOSStatusErrorDomain, code: errAENoSuchObject)
                    }
                } else {
                    writes += 1
                }
                return try deliver(event)
            }
            let request = try Request([
                "task": "Open \(base)/target in Chrome.", "mode": "act", "focus_app": BrowserIntent.chrome,
            ])
            guard let visit = request.browser, !visit.required, visit.target == address else {
                throw Problem("invalid_visit", "")
            }
            let selected = try chrome.select(visit)
            try selected.confirm()
            try require(reads > 1 && writes <= 2 && selected.outcome == .tab, "read_recovery_failed")
            try require(current() == base + "/target", "wrong_background_tab")
            let writesBefore = writes
            loseObject = true
            try selected.confirm()
            try require(!loseObject && writes == writesBefore, "recovery_replayed_selection")
            loseObject = true
            do {
                try selected.confirm()
                throw Problem("unbounded_recovery", "")
            } catch let error as Problem where error == BrowserPicker.objectGone {}
            try require(writes == writesBefore, "extra_write")
            // A real tab switch must still veto the handoff after recovery.
            _ = try select(.url(base + "/left"))
            do {
                try selected.confirm()
                throw Problem("stale_tab_accepted", "")
            } catch let error as Problem where error == BrowserPicker.tabChanged {}
            _ = try select(.url(base + "/right"))
            do {
                try selected.confirm()
                throw Problem("stale_selection_accepted", "")
            } catch let error as Problem where error == BrowserPicker.windowChanged {}
            _ = try select(address)
            guard let reading = CodexWindow.capture(nil, fromMCP: true) else {
                throw Problem("no_chrome_origin", "")
            }
            try require(reading.pid == pid && reading.chromeOrigin != nil, "wrong_chrome_origin")
            try require(reading.chromeOrigin == chrome.position(), "wrong_starting_position")
            for path in ["/left", "/right"] {
                var destination = reading
                let work = try select(.url(base + path))
                guard case .selected(let tab) = work.chrome else { throw BrowserPicker.missing }
                destination.work = tab.process
                destination.workTabHash = tab.idHash
                let saved = try JSONEncoder().encode(destination)
                try require(!String(decoding: saved, as: UTF8.self).contains(base), "url_persisted")
                let restored = try JSONDecoder().decode(CodexWindow.self, from: saved)
                try require(restored.restore(since: start) == "restored", "chrome_return_failed")
                try require(until(1) { current() == base + "/target" }, "wrong_return_tab")
            }
            var abandoned = reading
            guard case .selected(let work) = try select(.url(base + "/left")).chrome else {
                throw BrowserPicker.missing
            }
            abandoned.work = work.process
            abandoned.workTabHash = work.idHash
            _ = try select(.url(base + "/right"))
            try require(abandoned.restore(since: start) == "window_changed", "stole_focus")
            try require(current() == base + "/right", "stole_tab")
            _ = try select(address)
        }
        let reused = try select(.url(base + "/missing"), strict: false)
        try require(reused.outcome == .window, "wrong_fallback")
        do {
            _ = try select(.url(base + "/missing"))
            throw Problem("missing_tab_was_accepted", "")
        } catch let error as Problem where error == BrowserPicker.missing {}
        // Start the first live step on the other window with the target
        // in a background tab. Never load the target by navigating to it.
        if automation {
            _ = try select(.url(base + "/left"))
        }
        _ = try select(.url(base + "/right"), ax: true)
        try layout()
        if let origin { _ = origin.restore(since: start) }
        print(encode(["layout": "intact", "automation": automation]))
    }
}
