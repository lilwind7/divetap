import AppKit
import ApplicationServices
import Security

typealias AX = AXUIElement

extension AXUIElement {
    func read(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, ("AX" + key) as CFString, &result) == .success else { return nil }
        return result
    }

    func string(_ key: String) -> String? { read(key) as? String }
    func flag(_ key: String) -> Bool { read(key) as? Bool == true }
    var children: [AX] { read("Children") as? [AX] ?? [] }

    func element(_ key: String) -> AX? {
        guard let raw = read(key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AX)
    }

    var windowFrame: CGRect? {
        var frame = CGRect.zero
        guard let origin = read("Position"), let size = read("Size"),
            CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
            AXValueGetValue(origin as! AXValue, .cgPoint, &frame.origin),
            AXValueGetValue(size as! AXValue, .cgSize, &frame.size), !frame.isEmpty
        else { return nil }
        return frame.integral
    }

    func press() -> Bool {
        flag("Enabled") && AXUIElementPerformAction(self, kAXPressAction as CFString) == .success
    }

    func write(_ key: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, ("AX" + key) as CFString, value) == .success
    }

    func find(_ predicate: (AX) -> Bool) -> AX? {
        var todo = [self]
        for _ in 0..<150 {
            guard let node = todo.popLast() else { break }
            if predicate(node) { return node }
            todo.append(contentsOf: node.children.reversed())
        }
        return nil
    }
}

enum OfficialApp {
    static let bundleID = "com.openai.sky.dive"
    static let hostID = "com.openai.codex"
    static let missing = Problem(
        "not_running", "Open Skydive from ChatGPT on this Mac and finish setup. Leave it in typing mode.")
    static let permission = Problem(
        "accessibility",
        "Enable Accessibility for the trusted host running DiveTap in System Settings → Privacy & Security, then reopen the host."
    )

    static func running() throws -> NSRunningApplication {
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard let app = instances.first else { throw missing }
        guard instances.count == 1, !app.isTerminated else {
            throw Problem("multiple_instances", "Leave exactly one official Skydive instance running.")
        }
        try verify(app)
        return app
    }

    // Verify the live guest, not just a matching bundle filename or the app on disk.
    static func verify(_ app: NSRunningApplication, host: Bool = false) throws {
        let identifier = host ? hostID : bundleID
        let rule =
            #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "2DC432GLL2""#
        let attributes = [kSecGuestAttributePid: NSNumber(value: app.processIdentifier)] as CFDictionary
        var guest: SecCode?
        var requirement: SecRequirement?
        guard !app.isTerminated, app.bundleIdentifier == identifier,
            SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
            SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
            SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
        else {
            throw Problem(
                "signature", "Could not verify the running OpenAI app's bundle and Apple team signature.")
        }
    }
}

struct Menu {
    private let items: [String: AX]

    init(root: AX) throws {
        guard let group = root.element("MenuBar")?.children.first(where: { $0.string("Title") == "Session" }),
            let menu = group.children.first, menu.string("Role") == "AXMenu"
        else { throw Self.incompatible }
        // A title read is a cross-process message. Index a single snapshot,
        // then refetch the menu after any transition or before Return.
        var controls: [String: AX] = [:]
        for node in menu.children {
            guard let title = node.string("Title"), !title.isEmpty else { continue }
            guard controls.updateValue(node, forKey: title) == nil else { throw Self.incompatible }
        }
        items = controls
        guard
            ["Show Composer", "Hide Composer", "Stop Skydive and Hide Composer", "Stop Skydive"].contains(where: {
                item($0) != nil
            })
        else { throw Self.incompatible }
    }

    static let incompatible = Problem(
        "unsupported_ui",
        "Skydive's English Session controls are unavailable. Finish setup and check the app version and language.")
    func item(_ title: String) -> AX? { items[title] }
    var closed: Bool { item("Show Composer")?.flag("Enabled") == true }
    var voice: Bool { item("Stop Voice") != nil }
    var busy: Bool { item("Stop Skydive")?.flag("Enabled") == true }

    func ensureIdle() throws {
        guard !voice else {
            throw Problem("voice_active", "Turn off voice in Skydive first. The current session was left alone.")
        }
        guard !busy else { throw Problem("busy", "Skydive is working. Wait for it to finish.") }
        guard
            closed || item("Hide Composer")?.flag("Enabled") == true
                || (item("Stop Skydive and Hide Composer") != nil
                    && item("Stop Skydive")?.read("Enabled") as? Bool == false)
        else { throw Self.incompatible }
    }
}
