import AppKit
import ApplicationServices

/// Opt-in only. Use the running host's own sidebar so it can supply its session.
/// Do not read credentials, type into ChatGPT or fall back to a coordinate click.
enum HostLauncher {
    private static let unavailable = Problem(
        "launch_unavailable",
        "Show the ChatGPT sidebar in English or Simplified Chinese and open Skydive manually if needed.")
    private static var absent: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.bundleID).isEmpty
    }

    static func isLaunchButton(title: String?, description: String?, peers: [String]) -> Bool {
        let labels = ["Open Skydive", "打开 Skydive"]
        let names = [title, description].compactMap { $0 }.filter { !$0.isEmpty }
        return peers == ["AXPopUpButton", "AXPopUpButton", "AXButton"]
            && names.contains(where: labels.contains) && Set(names).count == 1
    }

    // Limit traversal to the shell and the sidebar. Skip chat regions, links,
    // embedded pages, lists, static text, input fields and the current document.
    private static func sidebarButton(_ root: AX) -> AX? {
        guard let window = root.element("MainWindow"), !window.flag("Minimized") else { return nil }
        var queue: [(AX, Bool, Bool)] = [(window, false, false)]
        var next = 0
        var match: AX?
        let deadline = clockNow() + 0.75
        while next < queue.count {
            guard next < 450, clockNow() < deadline else { return nil }
            let (node, inPage, inSidebar) = queue[next]
            next += 1
            guard let role = node.string("Role"),
                ["AXWindow", "AXGroup", "AXScrollArea", "AXWebArea", "AXSplitGroup"].contains(role)
            else { continue }
            if inPage && role == "AXWebArea" { continue }
            let subrole = node.string("Subrole") ?? ""
            let sidebar = inPage && subrole == "AXLandmarkComplementary"
            if subrole.hasPrefix("AXLandmark") && !sidebar { continue }
            let children = node.children
            if inSidebar, children.count == 3, let button = children.last,
                button.string("Role") == "AXButton",
                isLaunchButton(
                    title: button.string("Title"), description: button.string("Description"),
                    peers: children.compactMap { $0.string("Role") }), button.flag("Enabled")
            {
                guard match == nil else { return nil }
                match = button
            }
            for child in children.prefix(32) {
                queue.append((child, inPage || role == "AXWebArea", inSidebar || sidebar))
            }
        }
        return match
    }

    private static func openFromSidebar(cancelled: () -> Bool) throws {
        let hosts = NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.hostID)
        guard hosts.count == 1, let host = hosts.first else { throw unavailable }
        try OfficialApp.verify(host, host: true)
        guard !cancelled() else { throw Problem("cancelled", "Cancelled before launch.") }
        if !host.isActive {
            _ = host.activate(options: [])
            guard until(1, condition: { host.isActive }) else { throw unavailable }
        }
        let root = AXUIElementCreateApplication(host.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.45)
        let enhanced = root.read("EnhancedUserInterface") as? Bool
        // Some host builds change this attribute even when the call returns an
        // AX error. Check the effective value and restore only a known false.
        if enhanced == false { _ = root.write("EnhancedUserInterface", kCFBooleanTrue) }
        defer {
            if enhanced == false, !host.isTerminated, root.flag("EnhancedUserInterface") {
                _ = root.write("EnhancedUserInterface", kCFBooleanFalse)
            }
        }
        var button: AX?
        let found = until(4) {
            if cancelled() || !absent { return true }
            button = sidebarButton(root)
            return button != nil
        }
        guard !cancelled() else { throw Problem("cancelled", "Cancelled before launch.") }
        guard absent else { throw OfficialApp.missing }
        guard found, let button else { throw unavailable }
        try OfficialApp.verify(host, host: true)
        var pid: pid_t = 0
        guard AXUIElementGetPid(button, &pid) == .success, pid == host.processIdentifier,
            let fresh = sidebarButton(root), CFEqual(fresh, button), absent, host.isActive,
            !cancelled(), fresh.press()
        else { throw unavailable }
    }

    static func openIfNeeded(cancelled: () -> Bool) throws {
        guard absent else { return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw OfficialApp.permission }
        let previous = NSWorkspace.shared.frontmostApplication
        defer {
            if let previous, !previous.isTerminated, !previous.isActive,
                let active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                active == OfficialApp.hostID || active == OfficialApp.bundleID
            {
                _ = previous.activate(options: [])
            }
        }
        try openFromSidebar(cancelled: cancelled)
        guard
            until(
                10,
                condition: {
                    NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.bundleID).first?
                        .isFinishedLaunching == true
                })
        else { throw unavailable }
        let app = try OfficialApp.running()
        try Skydive(app: app).settleNewSession()
    }
}
