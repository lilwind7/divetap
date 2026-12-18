import AppKit
import ApplicationServices

extension CodexWindow {
    static let lifetime: Double = 120

    static func requested(_ option: Bool?, foreground: Bool, desktop: Bool) -> Bool {
        option ?? (foreground || desktop)
    }

    // The work app may already be in front by the time Codex calls the tool.
    // The environment is only a hint. The actual target must still pass signing
    // and window identity checks, including when the caller explicitly opts in.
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

    private static func host() -> NSRunningApplication? {
        _ = RunLoop.current.run(mode: .default, before: Date())
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.hostID)
        guard apps.count == 1, let app = apps.first, !app.isTerminated, !app.isHidden else { return nil }
        return app
    }

    // AX has no public window-number property on the Codex host. Correlate
    // geometry with its own normal windows. Ambiguous matches fail closed.
    private static func identify(_ app: NSRunningApplication) -> (CodexWindow, AX, AX)? {
        let pid = app.processIdentifier
        guard AXIsProcessTrusted(), unlocked(), (try? OfficialApp.verify(app, host: true)) != nil,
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

    static func capture(_ option: Bool?, workApp: String? = nil) -> CodexWindow? {
        guard option != false, let app = host(),
            requested(option, foreground: app.isActive, desktop: calledByDesktop(app)),
            var target = identify(app)?.0
        else { return nil }
        let work: NSRunningApplication?
        if let workApp {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: workApp)
            work = apps.count == 1 ? apps.first : nil
        } else {
            work = NSWorkspace.shared.frontmostApplication
        }
        if let work, work.processIdentifier != target.pid, work.bundleIdentifier != OfficialApp.bundleID,
            let start = try? MacDesktop().startTime(work.processIdentifier)
        {
            target.work = WorkProcess(pid: work.processIdentifier, launch: start)
        }
        return target
    }

    // Synthetic mouse and keyboard input also resets the macOS idle timer.
    // Keep the return armed while the known work process or Skydive is in
    // front. Leave another foreground app alone if the user switched away.
    private func stillOnTask() -> Bool {
        guard let work else { return true }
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
        guard let app = Self.host(), app.processIdentifier == pid,
            let (current, root, window) = Self.identify(app), current.launch == launch, current.number == number
        else { return "window_changed" }
        if root.flag("Frontmost") { return "already_front" }
        let age = Date().timeIntervalSince1970 - created
        guard (0...Self.lifetime).contains(age) else { return "expired" }
        guard stillOnTask() else { return "foreground_changed" }
        return bringForward(app, root: root, window: window) ? "restored" : "unavailable"
    }
}

private func bringForward(_ app: NSRunningApplication, root: AX, window: AX) -> Bool {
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
