import AppKit
import ApplicationServices

extension CodexWindow {
    static let lifetime: Double = 120

    static func requested(_ option: Bool?, foreground: Bool, desktop: Bool) -> Bool {
        option ?? (foreground || desktop)
    }

    // A desktop caller enables automatic return for CLI calls. It never
    // selects the destination. Only the foreground window can do that.
    private static func calledByDesktop(_ host: NSRunningApplication) -> Bool {
        if ProcessInfo.processInfo.environment["CODEX_INTERNAL_ORIGINATOR_OVERRIDE"] == "Codex Desktop" {
            return true
        }
        var pid = getppid()
        for _ in 0..<16 {
            if pid == host.processIdentifier { return true }
            guard pid > 1 else { break }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            pid = pid_t(info.pbi_ppid)
        }
        return false
    }

    static func unlocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
            && session["kCGSSessionOnConsoleKey"] as? Bool != false
    }

    static func host() -> NSRunningApplication? {
        _ = RunLoop.current.run(mode: .default, before: Date())
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.hostID)
        guard apps.count == 1, let app = apps.first, !app.isTerminated, !app.isHidden else { return nil }
        return app
    }

    // AX has no public window-number property on the Codex host. Correlate
    // geometry with its own normal windows. Ambiguous matches fail closed.
    static func identify(_ app: NSRunningApplication) -> (CodexWindow, AX, AX)? {
        let pid = app.processIdentifier
        guard AXIsProcessTrusted(), unlocked(), !app.isTerminated, !app.isHidden,
            let bundle = app.bundleIdentifier, bundle != OfficialApp.bundleID,
            bundle != OfficialApp.hostID || (try? OfficialApp.verify(app, host: true)) != nil,
            let start = try? MacDesktop().startTime(pid)
        else { return nil }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.2)
        guard let window = root.element("FocusedWindow") ?? root.element("MainWindow"),
            window.string("Role") == "AXWindow", window.string("Subrole") == "AXStandardWindow",
            window.read("Minimized") as? Bool == false, !window.flag("Modal"),
            let origin = window.read("Position"), let size = window.read("Size"),
            CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &frame.origin),
            AXValueGetValue(size as! AXValue, .cgSize, &frame.size), !frame.isEmpty,
            let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let numbers = list.compactMap { item -> CGWindowID? in
            guard item[kCGWindowOwnerPID as String] as? pid_t == pid,
                item[kCGWindowLayer as String] as? Int == 0,
                let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds),
                frame.integral == rect.integral
            else { return nil }
            return item[kCGWindowNumber as String] as? CGWindowID
        }
        guard numbers.count == 1, let number = numbers.first, number != 0 else { return nil }
        return (CodexWindow(pid: pid, launch: start, number: number), root, window)
    }

    static func capture(_ option: Bool?, workApp: String? = nil, fromMCP: Bool = false) -> CodexWindow? {
        guard option != false, AXIsProcessTrusted(), unlocked() else { return nil }
        _ = RunLoop.current.run(mode: .default, before: Date())
        // Wait briefly for NSWorkspace after a switch, then independently
        // verify the active process through Accessibility before using it.
        var front: NSRunningApplication?
        guard
            until(
                0.12,
                condition: {
                    guard let candidate = NSWorkspace.shared.frontmostApplication else { return false }
                    let root = AXUIElementCreateApplication(candidate.processIdentifier)
                    AXUIElementSetMessagingTimeout(root, 0.1)
                    guard root.flag("Frontmost") else { return false }
                    front = candidate
                    return true
                }), let app = front
        else { return nil }
        let isCodex = app.bundleIdentifier == OfficialApp.hostID
        guard
            requested(
                option, foreground: isCodex, desktop: fromMCP || isCodex || host().map(calledByDesktop) == true),
            let (original, root, _) = identify(app), root.flag("Frontmost")
        else { return nil }
        var target = original
        if !isCodex {
            target.external = true
            if let chrome = ChromeTabs(app) {
                target.chromeOrigin = try? chrome.position()
            }
        }
        if let workApp {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: workApp)
            if apps.count == 1, let work = apps.first, work.bundleIdentifier != OfficialApp.bundleID,
                let start = try? MacDesktop().startTime(work.processIdentifier)
            {
                target.work = WorkProcess(pid: work.processIdentifier, launch: start)
            }
        }
        guard root.flag("Frontmost") else { return nil }
        return target
    }

    // Synthetic mouse and keyboard input also resets the macOS idle timer.
    // Keep the return armed while the known work process or Skydive is in
    // front. Leave another foreground app alone if the user switched away.
    private func stillOnTask() -> Bool {
        guard let work else { return external != true || (try? OfficialApp.running())?.isActive == true }
        func inFront(_ pid: pid_t) -> Bool {
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.2)
            return root.flag("Frontmost")
        }
        if (try? MacDesktop().startTime(work.pid)) == work.launch, inFront(work.pid) { return true }
        guard let skydive = try? OfficialApp.running() else { return false }
        return inFront(skydive.processIdentifier)
    }

    func restore(since created: Double) -> String {
        let age = Date().timeIntervalSince1970 - created
        guard (0...Self.lifetime).contains(age) else { return "expired" }
        guard Self.unlocked(), AXIsProcessTrusted(),
            let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, !app.isHidden,
            (try? MacDesktop().startTime(pid)) == launch,
            external == true || app.bundleIdentifier == OfficialApp.hostID
        else { return "window_changed" }

        var switched = false
        if let chromeOrigin, let workTabHash, work?.pid == pid {
            guard let chrome = ChromeTabs(app) else { return "unavailable" }
            guard stillOnTask() else { return "foreground_changed" }
            do { switched = try chrome.restore(chromeOrigin, from: workTabHash) } catch { return "window_changed" }
        }
        guard let (current, root, window) = Self.identify(app),
            current.launch == launch, current.number == number
        else { return "window_changed" }
        if root.flag("Frontmost") { return switched ? "restored" : "already_front" }
        guard stillOnTask() else { return "foreground_changed" }
        return bringForward(app, root: root, window: window) ? "restored" : "unavailable"
    }
}

func bringForward(_ app: NSRunningApplication, root: AX, window: AX) -> Bool {
    func inFront() -> Bool {
        root.flag("Frontmost") && root.element("FocusedWindow").map { CFEqual($0, window) } == true
    }
    if inFront() { return true }
    _ = app.activate(options: [])
    if !until(0.12, condition: inFront), !app.isTerminated, !app.isHidden, !window.flag("Minimized") {
        _ = root.write("Frontmost", kCFBooleanTrue)
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
    return until(0.3, condition: inFront)
}

extension MacDesktop {
    /// Only raise a caller-named running app. Never infer one from a previous
    /// task, a title or the list of recently used applications.
    func showWorkApp(_ bundle: String) throws -> NSRunningApplication {
        let unavailable = Problem(
            "focus_app_unavailable",
            "Show one running instance of the requested work app with an accessible window.")
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        guard AXIsProcessTrusted(), CodexWindow.unlocked(), apps.count == 1, let app = apps.first,
            !app.isTerminated, !app.isHidden, app.bundleIdentifier == bundle
        else { throw unavailable }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let window = root.element("FocusedWindow") ?? root.element("MainWindow"),
            window.string("Role") == "AXWindow", window.read("Minimized") as? Bool == false,
            !window.flag("Modal"), bringForward(app, root: root, window: window)
        else { throw unavailable }
        return app
    }
}
