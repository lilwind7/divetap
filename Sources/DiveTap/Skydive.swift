import AppKit
import ApplicationServices

protocol Desktop {
    func prepareBrowser(_ intent: BrowserIntent, explicitApp: Bool) throws -> BrowserSelection?
    func submit(_ text: String, focusApp: String?, browser: BrowserSelection?, commit: () throws -> Void) throws
    func baseline(_ check: Check) throws -> Evidence
    func verify(_ evidence: Evidence) -> Bool
}

/// Only the signed Skydive process receives events. Never use the pasteboard,
/// a global shortcut, a click by coordinates, or a character aimed at "frontmost".
final class Skydive {
    struct Access {
        let accessibility = AXIsProcessTrusted()
        let postEvents = CGPreflightPostEventAccess()
    }

    private let app: NSRunningApplication
    private let root: AX

    init(app: NSRunningApplication, access: Access = Access()) throws {
        guard access.accessibility, access.postEvents else { throw OfficialApp.permission }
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
        "existing_draft", "Skydive has unsent text. Nothing sent. Preserve the draft and wait for the user.")
    private static let unavailable = Problem(
        "editor_unavailable",
        "Cannot read the Skydive input field. Nothing sent. Check typing mode before retrying.")

    static func checkEditor(_ text: String?) throws {
        guard let text else { throw unavailable }
        guard text.isEmpty else { throw draft }
    }
    private static let focus = Problem(
        "focus_lost",
        "Could not verify the exact Skydive input and focus. No Return was sent. Inspect the composer.")

    private func idleEditor() throws -> AX? {
        try CodexWindow.requireDesktop()
        let menu = try Menu(root: root)
        try menu.ensureIdle()
        if menu.closed {
            guard launcher == nil else { throw Menu.incompatible }
            return nil
        }
        // A menu can become visible before SwiftUI exposes the input field.
        var field = editor
        var text = field?.string("Value")
        if text == nil {
            pump(0.15)
            try Menu(root: root).ensureIdle()
            field = editor
            text = field?.string("Value")
        }
        try Self.checkEditor(text)
        return field
    }

    func inspect() throws -> String { try idleEditor() == nil ? "closed" : "empty" }

    // Only the caller that opened this new process can switch it to typing.
    // Require a stable, idle session before a separate submit can begin.
    func settleNewSession() throws {
        var stable: Double?
        var lastState: String?
        var switched = false
        guard
            until(
                10,
                condition: {
                    if !switched, let menu = try? Menu(root: root), menu.voice, !menu.busy {
                        switched = menu.item("Stop Voice")?.press() == true
                    }
                    guard let state = try? inspect() else {
                        stable = nil
                        return false
                    }
                    // The host briefly reports "closed" during handover, then builds
                    // the real text field. Do not toggle that provisional composer.
                    if let stable, lastState == state {
                        return clockNow() - stable >= (state == "closed" ? 3.5 : 0.35)
                    }
                    lastState = state
                    stable = clockNow()
                    return false
                })
        else {
            throw Problem("launch_not_ready", "Open Skydive in typing mode and finish setup before continuing.")
        }
    }

    private func prepare() throws -> AX {
        let field: AX
        if let ready = try idleEditor() {
            field = ready
        } else {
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
                        if menu.voice && !menu.busy && !switched {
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
            guard let opened = try idleEditor() else { throw Self.unavailable }
            field = opened
        }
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
        guard !app.isTerminated, field.flag("Focused"), let window = launcher,
            let focusedWindow = root.element("FocusedWindow"), CFEqual(window, focusedWindow)
        else { return false }
        if let current = root.element("FocusedUIElement"), CFEqual(current, field),
            let owner = field.element("Window"), CFEqual(owner, window),
            field.string("Role") == "AXTextArea", field.string("Description") == "Instructions"
        {
            return true
        }
        // Some app versions report a wrapper as the focused element.
        guard
            let current = window.find({
                $0.string("Role") == "AXTextArea" && $0.string("Description") == "Instructions"
            })
        else { return false }
        return CFEqual(field, current)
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
        let head = "Task: "
        guard text.hasPrefix(head) else { throw Self.focus }
        let tail = String(text.dropFirst(head.count))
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

    // Only poll after preparing our own draft. Pre-existing work still fails
    // immediately. A different native row will independently veto commit.
    static func confirmIdle(
        inspect: () throws -> Void, unchanged: () -> Bool,
        now: () -> Double = clockNow, pause: (Double) -> Void = pump
    ) throws {
        let deadline = now() + 4
        while true {
            do {
                try inspect()
                return
            } catch let error as Problem where error.code == "busy" && now() < deadline {
                guard unchanged() else { throw focus }
                pause(0.06)
            }
        }
    }

    // Before Return only. Never edit a partial match, another field or a draft
    // that changed after selection. The full prompt includes a random nonce.
    private func discardUnsent(_ text: String, field: AX) {
        var range = CFRange(location: 0, length: text.utf16.count)
        guard (try? OfficialApp.verify(app)) != nil,
            (try? Menu(root: root).ensureIdle()) != nil, focused(field),
            field.string("Value")?.utf8.elementsEqual(text.utf8) == true,
            let selection = AXValueCreate(.cfRange, &range), field.write("SelectedTextRange", selection),
            field.string("SelectedText")?.utf8.elementsEqual(text.utf8) == true,
            field.string("Value")?.utf8.elementsEqual(text.utf8) == true, field.flag("Focused")
        else { return }
        _ = field.write("SelectedText", "" as CFString)
    }

    func send(_ text: String, workApp: NSRunningApplication? = nil, commit: () throws -> Void) throws {
        let previous = workApp ?? NSWorkspace.shared.frontmostApplication
        let field = try prepare()
        try OfficialApp.verify(app)
        try CodexWindow.requireDesktop()
        try compose(text, into: field)
        var sent = false
        defer { if !sent { discardUnsent(text, field: field) } }
        let enter = try events(36)
        try OfficialApp.verify(app)
        try Self.confirmIdle(
            inspect: { try Menu(root: root).ensureIdle() },
            unchanged: {
                focused(field) && field.string("Value")?.utf8.elementsEqual(text.utf8) == true
            })
        guard focused(field), field.string("Value")?.utf8.elementsEqual(text.utf8) == true else { throw Self.focus }
        try CodexWindow.requireDesktop()
        try commit()
        guard CodexWindow.unlocked(), focused(field), field.string("Value")?.utf8.elementsEqual(text.utf8) == true
        else { throw Self.focus }
        post(enter)
        sent = true
        // The composer may have covered the work window. Only the matching
        // terminal receipt can initiate the return to Codex.
        if let previous, previous != app, previous.bundleIdentifier != OfficialApp.hostID,
            !previous.isTerminated, root.flag("Frontmost")
        {
            _ = previous.activate(options: [])
        }
    }
}

struct MacDesktop: Desktop {
    var browserResolver: (BrowserIntent, Bool) throws -> NSRunningApplication? = BrowserPicker.resolve

    func prepareBrowser(_ intent: BrowserIntent, explicitApp: Bool) throws -> BrowserSelection? {
        _ = RunLoop.current.run(mode: .default, before: Date())
        guard let app = try browserResolver(intent, explicitApp) else { return nil }
        _ = try Skydive(app: OfficialApp.running()).inspect()
        return try BrowserPicker.select(intent, in: app)
    }

    func submit(_ text: String, focusApp: String?, browser: BrowserSelection?, commit: () throws -> Void) throws {
        _ = RunLoop.current.run(mode: .default, before: Date())
        let skydive = try Skydive(app: OfficialApp.running())
        let workApp =
            try browser?.app
            ?? focusApp.map { bundle in
                _ = try skydive.inspect()
                return try showWorkApp(bundle)
            }
        try skydive.send(text, workApp: workApp, commit: commit)
    }

    static func doctor() -> Object {
        _ = RunLoop.current.run(mode: .default, before: Date())
        let access = Skydive.Access()
        var info: Object = [
            "status": "doctor", "version": version, "accessibility": access.accessibility,
            "post_events": access.postEvents, "signed": false, "ready": false, "store": false,
        ]
        var problems: [Object] = []
        do {
            let app = try OfficialApp.running()
            info["signed"] = true
            info["skydive_version"] =
                app.bundleURL.flatMap { Bundle(url: $0) }?.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            try CodexWindow.requireDesktop()
            info["composer"] = try Skydive(app: app, access: access).inspect()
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
