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
        guard args.count == 4, let pid = pid_t(args[2]),
            let app = NSRunningApplication(processIdentifier: pid),
            app.bundleIdentifier == BrowserIntent.chrome,
            args[3].matches(#"\Ahttp://127\.0\.0\.1:[0-9]+/[0-9a-f]+\z"#)
        else { throw BrowserPicker.unavailable }
        let base = args[3]
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.3)
        func layout() throws {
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
        try layout()
        if args[1] == "mcp" {
            let desktop = MacDesktop(browserResolver: { intent, _ in
                try layout()
                guard intent.bundle == BrowserIntent.chrome,
                    intent.target == address || intent.target == label
                else { throw BrowserPicker.unavailable }
                return app
            })
            MCPServer(desktop: desktop).serve()
            return
        }
        if args[1] == "verify" {
            try require(current() == base + "/target", "wrong_active_tab")
            return
        }
        guard args[1] == "check" else { throw BrowserPicker.unavailable }
        let start = Date().timeIntervalSince1970
        let origin = CodexWindow.capture(nil)
        func select(_ target: BrowserTarget?, strict: Bool = true, ax: Bool = false) throws -> BrowserSelection {
            let intent = BrowserIntent(bundle: BrowserIntent.chrome, target: target, required: strict)
            return try BrowserPicker.select(intent, in: app, accessibilityOnly: ax)
        }

        // Locate another window, then a background tab without Automation.
        let first = try select(.url(base + "/left"), ax: true)
        try require(current() == base + "/left", "wrong_window")
        let second = try select(label, ax: true)
        try require(current() == base + "/target", "wrong_title")
        try require(!first.valid() && second.valid(), "stale_tab_not_detected")
        _ = try select(.url(base + "/right"), ax: true)
        let automation = ChromeTabs(app) != nil
        if automation {
            _ = try select(address)
            try require(current() == base + "/target", "wrong_background_tab")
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
