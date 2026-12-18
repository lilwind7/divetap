import AppKit
import ApplicationServices

extension MacDesktop {
    private static let unreadable = Problem(
        "target_unreadable",
        "The visible window's static labels could not be read reliably. Use a smaller, accessible window.")

    // NSRunningApplication.launchDate is nil for some apps started by a shell.
    // A kernel start timestamp binds an observation to the same process even
    // if its PID is subsequently reused.
    private func startTime(_ pid: pid_t) throws -> UInt64 {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else {
            throw Problem("target_identity", "The target has no verifiable process start time.")
        }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    func baseline(_ check: Check) throws -> Evidence {
        guard AXIsProcessTrusted() else { throw OfficialApp.permission }
        // NSWorkspace updates on the main run loop. A stdio server may have
        // blocked on input since the target was launched.
        pump(0.04)
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: check.bundle)
        guard apps.count == 1, let app = apps.first else {
            throw Problem("target_instance", "Open exactly one instance of the app matching check_app.")
        }
        let evidence = Evidence(
            check: check, pid: app.processIdentifier, launch: try startTime(app.processIdentifier))
        guard try !hasLabel(evidence) else {
            throw Problem(
                "already_present",
                "The expected label was already present before submission. Choose a fresh postcondition.")
        }
        return evidence
    }

    func verify(_ evidence: Evidence) -> Bool {
        until(1.2) { (try? hasLabel(evidence)) == true }
    }

    /// Only inspect static labels, never a secure field, typed text, clipboard or screenshot.
    /// A partial baseline must never be treated as proof that the label was absent.
    private func hasLabel(_ evidence: Evidence) throws -> Bool {
        guard let app = NSRunningApplication(processIdentifier: evidence.pid),
            app.bundleIdentifier == evidence.check.bundle, !app.isTerminated, !app.isHidden,
            try startTime(evidence.pid) == evidence.launch
        else { throw Problem("target_changed", "The target app is hidden or its process identity changed.") }
        let root = AXUIElementCreateApplication(evidence.pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let window = root.element("FocusedWindow") ?? root.element("MainWindow"),
            window.string("Role") == "AXWindow", !window.flag("Minimized")
        else {
            throw Problem("target_window", "Show an accessible, non-minimized window in the target app.")
        }
        let limit = clockNow() + 1.25
        var queue = [window]
        var labels = 0
        var count = 0
        while let node = queue.popLast() {
            count += 1
            guard count <= 1200, clockNow() < limit, let role = node.string("Role") else { throw Self.unreadable }
            if ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"].contains(role)
                || node.string("Subrole") == "AXSecureTextField" || node.flag("ProtectedContent")
            {
                continue
            }
            if role == "AXStaticText" || role == "AXHeading" {
                for key in ["Value", "Title", "Description"] {
                    if let value = node.string(key), !value.isEmpty {
                        labels += 1
                        if digest(value) == evidence.check.targetHash { return true }
                    }
                }
            }
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &raw)
            if status == .success, let children = raw as? [AX] {
                guard queue.count + children.count + count <= 1200 else { throw Self.unreadable }
                queue.append(contentsOf: children)
            } else if status != .attributeUnsupported && status != .noValue {
                throw Self.unreadable
            }
        }
        guard labels > 0 else {
            throw Problem("target_no_labels", "The target window has no readable static labels.")
        }
        return false
    }
}
