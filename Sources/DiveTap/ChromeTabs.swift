import AppKit
import ApplicationServices

/// Chrome does not publish background tab URLs through Accessibility.
/// Use its scripting dictionary only when Automation is already authorized.
/// Send descriptors to this running PID, never a script or an "open" event.
struct ChromeTabs {
    private typealias Descriptor = NSAppleEventDescriptor
    private let app: NSRunningApplication
    private let destination: Descriptor

    init?(_ app: NSRunningApplication) {
        guard app.bundleIdentifier == BrowserIntent.chrome else { return nil }
        let target = Descriptor(processIdentifier: app.processIdentifier)
        guard AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr
        else { return nil }
        self.app = app
        destination = target
    }

    private struct Hit {
        let window: Descriptor
        let tab: Int
    }

    func select(_ intent: BrowserIntent) throws -> BrowserSelection {
        let deadline = clockNow() + 2
        let windows = try get("ID  ", of: all("cwin"))
        guard windows.numberOfItems > 0 else { throw BrowserPicker.unavailable }
        var first: Descriptor?
        var matches = [Hit]()
        var selected: Hit?
        let field: String
        if case .title = intent.target { field = "pnam" } else { field = "URL " }
        for position in 1...windows.numberOfItems {
            guard clockNow() < deadline, let id = windows.atIndex(position) else { throw BrowserPicker.unavailable }
            let window = try specifier("cwin", by: "ID  ", value: id)
            // Check mode before ever asking for tab metadata. Bind subsequent
            // requests by window ID so a reorder cannot change their scope.
            guard try usable(window) else { continue }
            if first == nil { first = window }
            guard let target = intent.target else { break }
            let values = try get(field, of: all("CrTb", in: window))
            guard values.numberOfItems > 0 else { continue }
            for index in 1...values.numberOfItems where target.matches(values.atIndex(index)?.stringValue) {
                let hit = Hit(window: window, tab: index)
                if position == 1, try get("acTI", of: window).int32Value == index { selected = hit }
                matches.append(hit)
            }
            if selected != nil { break }
        }
        let hit = try BrowserPicker.candidate(matches, current: selected, required: intent.required)
        guard let window = hit?.window ?? first, try usable(window) else { throw BrowserPicker.unavailable }
        var expectedTab: String?
        if let hit, let target = intent.target {
            let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(hit.tab)), in: window)
            guard let tabID = try get("ID  ", of: tab).stringValue, !tabID.isEmpty,
                target.matches(try get(field, of: tab).stringValue)
            else { throw BrowserPicker.changed }
            expectedTab = tabID
            if try get("acTI", of: window).int32Value != hit.tab {
                try setIndex(.tab, hit.tab, of: window)
            }
        }
        if try get("pidx", of: window).int32Value != 1 { try setIndex(.window, 1, of: window) }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.2)
        if !root.flag("Frontmost") { _ = app.activate(options: []) }
        let choice = BrowserSelection(outcome: hit == nil ? .window : .tab, app: app) {
            guard !app.isTerminated, !app.isHidden, (try? usable(window)) == true,
                (try? get("pidx", of: window).int32Value) == 1
            else { return false }
            guard let expectedTab, let target = intent.target else { return true }
            guard let active = try? property("acTa", of: window),
                (try? get("ID  ", of: active).stringValue) == expectedTab
            else { return false }
            return target.matches(try? get(field, of: active).stringValue)
        }
        guard until(0.5, condition: { root.flag("Frontmost") && choice.valid() }) else {
            throw BrowserPicker.changed
        }
        return choice
    }

    private func usable(_ window: Descriptor) throws -> Bool {
        try get("mode", of: window).stringValue == "normal" && !get("pmnd", of: window).booleanValue
    }

    // Four-character codes are constants from Chrome's installed scripting.sdef
    // and the macOS Apple Event Manager. No request text becomes a command.
    private func code(_ value: String) -> OSType {
        value.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    private func specifier(
        _ kind: String, by form: String, value: Descriptor, in parent: Descriptor? = nil
    ) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(kind)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(value, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(parent ?? Descriptor.null(), forKeyword: AEKeyword(keyAEContainer))
        guard let spec = record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else {
            throw BrowserPicker.unavailable
        }
        return spec
    }

    private func all(_ kind: String, in parent: Descriptor? = nil) throws -> Descriptor {
        var ordinal = OSType(kAEAll)
        guard let value = Descriptor(descriptorType: DescType(typeAbsoluteOrdinal), bytes: &ordinal, length: 4)
        else { throw BrowserPicker.unavailable }
        return try specifier(kind, by: "indx", value: value, in: parent)
    }

    private func property(_ name: String, of parent: Descriptor) throws -> Descriptor {
        try specifier("prop", by: "prop", value: Descriptor(typeCode: code(name)), in: parent)
    }

    private func get(_ name: String, of parent: Descriptor) throws -> Descriptor {
        guard let value = try send(property(name, of: parent)) else { throw BrowserPicker.changed }
        return value
    }

    private enum Index: String {
        case tab = "acTI"
        case window = "pidx"
    }

    private func setIndex(_ key: Index, _ index: Int, of window: Descriptor) throws {
        _ = try send(property(key.rawValue, of: window), value: Descriptor(int32: Int32(index)))
    }

    private func send(_ object: Descriptor, value: Descriptor? = nil) throws -> Descriptor? {
        let event = Descriptor(
            eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(value == nil ? kAEGetData : kAESetData),
            targetDescriptor: destination, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        if let value { event.setParam(value, forKeyword: AEKeyword(keyAEData)) }
        guard !app.isTerminated,
            let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 0.35),
            (reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0) == 0
        else { throw BrowserPicker.changed }
        return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }
}
