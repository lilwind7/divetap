// A test-only state setter. Never presses Return or writes into a field.
// Compile with Accessibility.swift and Support.swift. Not part of DiveTap.
import AppKit
import ApplicationServices

@main
enum BenchState {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Menu.incompatible }
            try prepare(CommandLine.arguments[1])
        } catch {
            print((error as? Problem)?.code ?? "unsafe_state")
            exit(1)
        }
    }

    static func prepare(_ state: String) throws {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess(),
            let desktop = CGSessionCopyCurrentDictionary() as? [String: Any],
            desktop["CGSSessionScreenIsLocked"] as? Bool != true,
            desktop["kCGSSessionOnConsoleKey"] as? Bool != false
        else { throw OfficialApp.permission }
        let apps = { NSRunningApplication.runningApplications(withBundleIdentifier: OfficialApp.bundleID) }
        if state == "cold", apps().isEmpty {
            print("cold")
            return
        }
        let app = try OfficialApp.running()
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        func current() throws -> String {
            let menu = try Menu(root: root)
            try menu.ensureIdle()
            guard let windows = root.read("Windows") as? [AX] else { throw Menu.incompatible }
            let launchers = windows.filter { $0.string("Title") == "Skydive Launcher" }
            if menu.closed, launchers.isEmpty { return "closed" }
            guard !menu.closed, launchers.count == 1, let window = launchers.first,
                let editor = window.find({
                    $0.string("Role") == "AXTextArea" && $0.string("Description") == "Instructions"
                }), editor.string("Value") == ""
            else { throw Problem("no_empty_editor", "Inspect the composer.") }
            return "warm"
        }
        let before = try current()
        if state == "inspect" || state == before {
            print(before)
            return
        }
        if state == "cold" {
            // Never terminate an app if an editor (including a draft) could be hidden.
            guard before == "warm", try current() == "warm",
                try Menu(root: root).item("Hide Composer")?.flag("Enabled") == true,
                app.terminate(), until(6, condition: { apps().isEmpty })
            else { throw Problem("cannot_quit", "Leave the app alone.") }
            print("cold")
            return
        }
        guard ["closed", "warm"].contains(state), try current() == before,
            try Menu(root: root).item(state == "closed" ? "Hide Composer" : "Show Composer")?.press() == true
        else { throw Menu.incompatible }
        var stopped = false
        guard
            until(
                8,
                condition: {
                    if state == "warm", !stopped, let menu = try? Menu(root: root), menu.voice, !menu.busy {
                        stopped = menu.item("Stop Voice")?.press() == true
                    }
                    return (try? current()) == state
                })
        else { throw Menu.incompatible }
        pump(0.35)
        guard try current() == state else { throw Menu.incompatible }
        print(state)
    }
}
