import AppKit
import ApplicationServices

/// The live precondition is scoped to one submission. Only local metadata
/// for a later explicit continuation can survive the call.
struct BrowserSelection {
    let outcome: BrowserOutcome
    let app: NSRunningApplication?
    var chrome: ChromeStart?
    let valid: () throws -> Bool

    func confirm() throws {
        guard try valid() else { throw BrowserPicker.changed }
    }
}

enum BrowserPicker {
    static let referenceUnavailable = Problem(
        "browser_reference_unavailable",
        "No usable receipt in this chat. No task sent. For a verified next step use the current browser_url or exact browser_title. Otherwise observe a unique browser_title_contains match before acting. Do not repeat the previous action or open a replacement."
    )
    static let expired = Problem(
        "browser_tab_unavailable",
        "Cannot confirm the original Chrome tab in this client. No task sent. Resolve the current page with an exact selector. Do not open a replacement."
    )
    static let changed = Problem(
        "browser_changed",
        "The selected window, tab or page no longer matches. No Skydive task sent. Confirm the target before continuing."
    )
    static let objectGone = Problem(
        "browser_object_unavailable",
        "Chrome lost a window or tab reference. No task sent. Confirm the original tab still exists."
    )
    static let windowChanged = Problem(
        "browser_window_changed",
        "The selected Chrome window is no longer the front usable window. No task sent. Confirm the original window."
    )
    static let windowUnverified = Problem(
        "browser_window_unverified",
        "Chrome window order is inconsistent and the focused window could not be verified. No task sent. Keep the intended window visible."
    )
    static let tabChanged = Problem(
        "browser_tab_changed",
        "The active Chrome tab ID changed. No task sent. Confirm the intended tab, even if the URL looks the same."
    )
    static let originChanged = Problem(
        "browser_origin_changed",
        "The original tab no longer has the expected scheme, host and port. No task sent. Verify the destination."
    )
    static let targetChanged = Problem(
        "browser_target_changed",
        "The page no longer matches the requested address or title. No task sent. Confirm the current target."
    )
    static let readTimeout = Problem(
        "browser_read_timeout",
        "Chrome did not answer a tab check after one local retry. No Skydive task sent. Keep the original target and let Chrome respond."
    )
    static let unreadable = Problem(
        "browser_read_failed",
        "Could not read Chrome's window or tab state. No Skydive task sent. Check Chrome and its Automation access."
    )
    static let selectionFailed = Problem(
        "browser_selection_failed",
        "Could not confirm Chrome selected the requested window or tab. No Skydive task sent. Check the selection without opening another page."
    )
    static let unavailable = Problem(
        "browser_unavailable", "Show one running browser instance with a usable window. No task was sent.")
    static let missing = Problem(
        "browser_tab_not_found",
        "No tab matched. No task sent. Keep required tab constraints. If selection was optional and read-only navigation is authorized, send the whole lookup with mode=inspect and no browser selectors. Do not guess another title."
    )
    static let ambiguous = Problem(
        "browser_tab_ambiguous",
        "Several tabs match. No task sent. Keep required tab constraints. If selection was optional and read-only navigation is authorized, use mode=inspect without selectors. Do not guess another title or ask for a link based on this alone."
    )

    static func candidate<T>(_ matches: [T], current: T?, required: Bool) throws -> T? {
        if let current { return current }
        guard matches.count <= 1 else { throw ambiguous }
        if required && matches.isEmpty { throw missing }
        return matches.first
    }

    static func resolve(_ intent: BrowserIntent, explicitApp: Bool) throws -> NSRunningApplication? {
        let workspace = NSWorkspace.shared
        let bundle =
            intent.bundle
            ?? workspace.urlForApplication(toOpen: URL(string: "https://example.invalid")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        guard let bundle, BrowserIntent.known.contains(bundle) else {
            if intent.required || explicitApp { throw unavailable }
            return nil
        }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        if apps.isEmpty && !intent.required && !explicitApp { return nil }
        guard apps.count == 1, let app = apps.first else { throw unavailable }
        // macOS can keep a browser running after its last window closed.
        // Only a non-strict navigation may proceed without a window.
        if !intent.required, !explicitApp, !app.isHidden {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.25)
            if let windows = root.read("Windows") as? [AX], windows.isEmpty { return nil }
        }
        return app
    }

    static func select(
        _ intent: BrowserIntent, in app: NSRunningApplication, accessibilityOnly: Bool = false
    ) throws -> BrowserSelection {
        guard AXIsProcessTrusted(), CodexWindow.unlocked(), !app.isTerminated, !app.isHidden,
            let id = app.bundleIdentifier, BrowserIntent.known.contains(id),
            intent.bundle == nil || intent.bundle == id
        else { throw unavailable }
        guard intent.from == nil || intent.pinned != nil else { throw expired }
        if !accessibilityOnly, let chrome = ChromeTabs(app) {
            return try chrome.select(intent)
        }
        guard intent.pinned == nil else { throw expired }
        guard intent.target?.discovery != true else { throw unavailable }
        return try selectAccessible(intent, app: app)
    }

    private static func selectAccessible(
        _ intent: BrowserIntent, app: NSRunningApplication
    ) throws -> BrowserSelection {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let current = root.element("FocusedWindow") ?? root.element("MainWindow")
        let windows = (root.read("Windows") as? [AX] ?? []).filter {
            $0.string("Subrole") == "AXStandardWindow" && $0.read("Minimized") as? Bool == false
                && !$0.flag("Modal")
        }
        guard !windows.isEmpty else { throw unavailable }
        let front = current.flatMap { main in windows.first { CFEqual($0, main) } }
        typealias Hit = (window: AX, tab: AX?)
        var hits = [Hit]()
        var selected: Hit?
        let deadline = clockNow() + 1.5
        if let target = intent.target {
            for window in windows {
                guard clockNow() < deadline else { throw unavailable }
                switch target {
                case .url:
                    if target.matches(window.string("Document")) {
                        hits.append((window, nil))
                        if let front, CFEqual(front, window) { selected = (window, nil) }
                    }
                case .titleContains, .resource: throw unavailable
                case .title:
                    for tab in try tabButtons(window, deadline: deadline) where target.matches(tab.string("Title"))
                    {
                        hits.append((window, tab))
                        if let front, CFEqual(front, window), tab.flag("Selected") { selected = (window, tab) }
                    }
                }
                if selected != nil { break }
            }
        }
        let hit = try candidate(hits, current: selected, required: intent.required)
        guard let window = hit?.window ?? front ?? windows.first,
            bringForward(app, root: root, window: window)
        else { throw unavailable }
        if let tab = hit?.tab, !tab.flag("Selected") {
            guard intent.target?.matches(tab.string("Title")) == true, tab.press() else { throw changed }
        }
        let choice = BrowserSelection(outcome: hit == nil ? .window : .tab, app: app) {
            guard !app.isTerminated, !app.isHidden, !window.flag("Minimized"),
                let active = root.element("FocusedWindow") ?? root.element("MainWindow"),
                CFEqual(active, window)
            else { return false }
            guard let hit, let target = intent.target else { return true }
            if let tab = hit.tab { return tab.flag("Selected") && target.matches(tab.string("Title")) }
            return target.matches(window.string("Document"))
        }
        guard try until(0.4, condition: choice.valid) else { throw changed }
        return choice
    }

    // Stay in native browser chrome. A page can contain a fake tab list.
    static func tabButtons(_ window: AX, deadline: Double) throws -> [AX] {
        var queue = window.children
        var next = 0
        while next < queue.count {
            guard clockNow() < deadline, next < 250 else { throw unavailable }
            let node = queue[next]
            next += 1
            switch node.string("Role") {
            case "AXTabGroup":
                return node.children.filter { $0.string("Subrole") == "AXTabButton" }
            case "AXGroup", "AXToolbar", "AXSplitGroup":
                queue.append(contentsOf: node.children.prefix(100))
            default: continue
            }
        }
        return []
    }
}
