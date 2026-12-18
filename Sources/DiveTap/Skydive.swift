import AppKit
import ApplicationServices

protocol Desktop {
    func submit(_ text: String, commit: () throws -> Void) throws
    func baseline(_ check: Check) throws -> Evidence
    func verify(_ evidence: Evidence) -> Bool
}

/// Only the signed Skydive process receives events. Never use the pasteboard,
/// a global shortcut, a click by coordinates, or a character aimed at "frontmost".
final class Skydive {
    private let app: NSRunningApplication
    private let root: AX

    init(app: NSRunningApplication) throws {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw OfficialApp.permission }
        self.app = app
        root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.45)
    }

    private var launcher: AX? {
        let windows = (root.read("Windows") as? [AX] ?? []).filter { $0.string("Title") == "Skydive Launcher" }
        return windows.count == 1 ? windows[0] : nil
    }

    private var editor: AX? {
        launcher?.find { $0.string("Role") == "AXTextArea" && $0.string("Description") == "Instructions" }
    }

    private static let draft = Problem(
        "existing_draft", "Skydive has a draft or the editor is unavailable. Clear it yourself when ready.")
    private static let focus = Problem(
        "focus_lost",
        "Could not verify the exact Skydive input and focus. No Return was sent. Inspect the composer.")

    func inspect() throws -> String {
        let menu = try Menu(root: root)
        try menu.ensureIdle()
        if menu.closed {
            guard launcher == nil else { throw Menu.incompatible }
            return "closed"
        }
        guard editor?.string("Value") == "" else { throw Self.draft }
        return "empty"
    }

    private func prepare() throws -> AX {
        if try inspect() == "closed" {
            guard try Menu(root: root).item("Show Composer")?.press() == true else { throw Menu.incompatible }
            // Only switch off voice if our own Show Composer just opened it.
            let began = clockNow()
            var switched = false
            var activated = false
            guard
                until(
                    7,
                    condition: {
                        guard let menu = try? Menu(root: root) else { return false }
                        if menu.voice && !switched {
                            switched = menu.item("Stop Voice")?.press() == true
                        }
                        if !menu.voice, !menu.closed, !menu.busy, editor != nil { return true }
                        // A cold SwiftUI launcher sometimes exposes only its backdrop.
                        if !activated, clockNow() - began > 0.75, !menu.voice, !menu.busy, launcher != nil {
                            activated = true
                            _ = app.activate(options: [])
                        }
                        return false
                    })
            else {
                throw Problem("composer", "Open the Skydive text composer and turn off voice before trying again.")
            }
        }
        _ = try inspect()
        guard let field = editor, field.string("Value") == "" else { throw Self.draft }
        if !focused(field) {
            _ = field.write("Focused", kCFBooleanTrue)
            if !until(0.15, condition: { self.focused(field) }) {
                _ = app.activate(options: [])
                _ = field.write("Focused", kCFBooleanTrue)
            }
        }
        guard until(0.65, condition: { self.focused(field) }), field.string("Value") == "" else { throw Self.focus }
        return field
    }

    private func focused(_ field: AX) -> Bool {
        guard !app.isTerminated, field.flag("Focused"), let current = editor, CFEqual(field, current),
            let window = launcher, let focusedWindow = root.element("FocusedWindow")
        else { return false }
        return CFEqual(window, focusedWindow)
    }

    private func events(_ code: CGKeyCode, _ text: String? = nil) throws -> [CGEvent] {
        try [true, false].map { isDown in
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
            else { throw OfficialApp.permission }
            event.flags = []
            if let text {
                let units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            return event
        }
    }

    private func post(_ events: [CGEvent]) {
        for event in events { event.postToPid(app.processIdentifier) }
    }

    private func compose(_ text: String, into field: AX) throws {
        // The editor needs a real text event to enter typing mode. Confirm only
        // a harmless prefix was received before sending any of the user's brief.
        let head = String(text.prefix(5))
        let tail = String(text.dropFirst(5))
        guard focused(field), field.string("Value") == "" else { throw Self.focus }
        post(try events(0, head))
        guard until(0.75, condition: { field.string("Value") == head }), focused(field)
        else {
            throw Problem(
                "prefix_mismatch",
                "Skydive did not receive the typing probe. Return was withheld. Check the text composer.")
        }
        if !field.write("SelectedText", tail as CFString) {
            guard field.string("Value") == head else { throw Self.focus }
            var chunk = ""
            for scalar in tail.unicodeScalars {
                if chunk.utf16.count + scalar.utf16.count > 16 {
                    guard field.flag("Focused"), !app.isTerminated else { throw Self.focus }
                    post(try events(0, chunk))
                    chunk = ""
                }
                chunk.unicodeScalars.append(scalar)
            }
            guard focused(field) else { throw Self.focus }
            if !chunk.isEmpty { post(try events(0, chunk)) }
        }
        guard until(0.85, condition: { field.string("Value")?.utf8.elementsEqual(text.utf8) == true })
        else {
            throw Problem(
                "draft_mismatch",
                "The brief did not arrive intact. Return was withheld. Inspect the Skydive composer.")
        }
    }

    func send(_ text: String, commit: () throws -> Void) throws {
        let previous = NSWorkspace.shared.frontmostApplication
        let field = try prepare()
        try OfficialApp.verify(app)
        try compose(text, into: field)
        let enter = try events(36)
        try OfficialApp.verify(app)
        try Menu(root: root).ensureIdle()
        guard focused(field), field.string("Value")?.utf8.elementsEqual(text.utf8) == true else { throw Self.focus }
        try commit()
        guard focused(field), field.string("Value")?.utf8.elementsEqual(text.utf8) == true else { throw Self.focus }
        post(enter)
        if let previous, previous != app, !previous.isTerminated, app.isActive {
            _ = previous.activate(options: [])
        }
    }
}

struct MacDesktop: Desktop {
    func submit(_ text: String, commit: () throws -> Void) throws {
        pump(0.02)
        try Skydive(app: OfficialApp.running()).send(text, commit: commit)
    }

    static func doctor() -> Object {
        pump(0.02)
        var info: Object = [
            "status": "doctor", "version": version, "accessibility": AXIsProcessTrusted(),
            "post_events": CGPreflightPostEventAccess(), "signed": false, "ready": false, "store": false,
        ]
        var problems: [Object] = []
        do {
            let app = try OfficialApp.running()
            info["signed"] = true
            info["skydive_version"] =
                app.bundleURL.flatMap { Bundle(url: $0) }?.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            info["composer"] = try Skydive(app: app).inspect()
        } catch let issue as Problem { problems.append(issue.output) } catch {
            problems.append(Menu.incompatible.output)
        }
        do {
            _ = try TaskStore().latest()
            info["store"] = true
        } catch let issue as Problem { problems.append(issue.output) } catch {
            problems.append(TaskStore.changed.output)
        }
        info["ready"] = problems.isEmpty
        info["issues"] = problems
        return info
    }
}
