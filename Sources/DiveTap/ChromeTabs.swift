import AppKit
import ApplicationServices

/// Chrome tab IDs survive navigation and reordering, but may be recycled
/// after a browser restart. Bind the ID to the process generation and origin.
struct ChromeTab: Codable, Equatable {
    let process: CodexWindow.WorkProcess
    let idHash: String
    let originHash: String

    init?(process: CodexWindow.WorkProcess, id: String, address: String?) {
        guard !id.isEmpty, let address, let url = BrowserTarget.address(address),
            let parts = URLComponents(string: url), let scheme = parts.scheme, let host = parts.host
        else { return nil }
        self.process = process
        idHash = digest(id)
        originHash = digest("\(scheme)\n\(host)\n\(parts.port ?? 0)")
    }
}

enum ChromeStart: Codable {
    case selected(ChromeTab)
    case window(ChromeTab)
    // An ordinary visit may need a new tab. Do not pin the unrelated tab
    // initially in front. Only accept the requested address after completion.
    case visit(CodexWindow.WorkProcess, addressHash: String)

    func completed() -> ChromeTab? {
        let process: CodexWindow.WorkProcess
        switch self {
        case .selected(let tab): return tab
        case .window(let tab): process = tab.process
        case .visit(let browser, _): process = browser
        }
        guard let app = NSRunningApplication(processIdentifier: process.pid),
            app.bundleIdentifier == BrowserIntent.chrome, !app.isTerminated, !app.isHidden,
            (try? MacDesktop().startTime(process.pid)) == process.launch, let chrome = ChromeTabs(app),
            let (tab, hash) = try? chrome.activeTab(process)
        else { return nil }
        switch self {
        case .visit(_, let expected): return hash == expected ? tab : nil
        case .window(let original), .selected(let original): return original == tab ? tab : nil
        }
    }
}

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

    fileprivate func activeTab(_ process: CodexWindow.WorkProcess) throws -> (ChromeTab, String)? {
        let first = try specifier("cwin", by: "indx", value: Descriptor(int32: 1))
        let window = try specifier("cwin", by: "ID  ", value: get("ID  ", of: first))
        guard try usable(window) else { return nil }
        let tab = try property("acTa", of: window)
        guard let id = try get("ID  ", of: tab).stringValue,
            let raw = try get("URL ", of: tab).stringValue, let url = BrowserTarget.address(raw),
            let anchor = ChromeTab(process: process, id: id, address: url),
            try get("ID  ", of: tab).stringValue == id,
            try get("pidx", of: window).int32Value == 1
        else { return nil }
        return (anchor, digest(url))
    }

    func select(_ intent: BrowserIntent) throws -> BrowserSelection {
        let deadline = clockNow() + 2
        let pid = app.processIdentifier
        let process = (try? MacDesktop().startTime(pid)).map { CodexWindow.WorkProcess(pid: pid, launch: $0) }
        let pin = intent.pinned
        if let pin, pin.process != process { throw BrowserPicker.expired }
        let windows = try get("ID  ", of: all("cwin"))
        guard windows.numberOfItems > 0 else { throw BrowserPicker.unavailable }
        var first: Descriptor?
        var matches = [Hit]()
        var selected: Hit?
        let field: String
        if pin != nil {
            field = "ID  "
        } else if case .title = intent.target {
            field = "pnam"
        } else {
            field = "URL "
        }
        func matchesTarget(_ value: String?) -> Bool {
            guard let value else { return false }
            if let pin { return pin.idHash == digest(value) }
            return intent.target?.matches(value) == true
        }
        for position in 1...windows.numberOfItems {
            guard clockNow() < deadline, let id = windows.atIndex(position) else { throw BrowserPicker.unavailable }
            let window = try specifier("cwin", by: "ID  ", value: id)
            // Check mode before ever asking for tab metadata. Bind subsequent
            // requests by window ID so a reorder cannot change their scope.
            guard try usable(window) else { continue }
            if first == nil { first = window }
            guard intent.target != nil || pin != nil else { break }
            let values = try get(field, of: all("CrTb", in: window))
            guard values.numberOfItems > 0 else { continue }
            for index in 1...values.numberOfItems where matchesTarget(values.atIndex(index)?.stringValue) {
                let hit = Hit(window: window, tab: index)
                if position == 1, try get("acTI", of: window).int32Value == index { selected = hit }
                matches.append(hit)
            }
            if selected != nil { break }
        }
        if pin != nil, matches.isEmpty { throw BrowserPicker.expired }
        let hit = try BrowserPicker.candidate(matches, current: selected, required: intent.required)
        guard let window = hit?.window ?? first, try usable(window) else { throw BrowserPicker.unavailable }
        var expectedTab: String?
        var expectedURL: String?
        var start: ChromeStart?
        if let hit {
            let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(hit.tab)), in: window)
            guard let tabID = try get("ID  ", of: tab).stringValue, !tabID.isEmpty,
                matchesTarget(try get(field, of: tab).stringValue)
            else { throw BrowserPicker.changed }
            if let process {
                let url = try? get("URL ", of: tab).stringValue
                let anchor = ChromeTab(process: process, id: tabID, address: url)
                if let pin {
                    guard anchor == pin else { throw BrowserPicker.expired }
                    expectedURL = url
                }
                start = anchor.map(ChromeStart.selected)
            }
            expectedTab = tabID
            if try get("acTI", of: window).int32Value != hit.tab {
                try setIndex(.tab, hit.tab, of: window)
            }
        } else if let process {
            if case .url(let url) = intent.target {
                start = .visit(process, addressHash: digest(url))
            } else if let active = try? property("acTa", of: window),
                let id = try? get("ID  ", of: active).stringValue,
                let url = try? get("URL ", of: active).stringValue,
                let anchor = ChromeTab(process: process, id: id, address: url)
            {
                expectedTab = id
                expectedURL = url
                start = .window(anchor)
            }
        }
        if try get("pidx", of: window).int32Value != 1 { try setIndex(.window, 1, of: window) }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.2)
        if !root.flag("Frontmost") { _ = app.activate(options: []) }
        let choice = BrowserSelection(outcome: hit == nil ? .window : .tab, app: app, chrome: start) {
            guard !app.isTerminated, !app.isHidden, (try? usable(window)) == true,
                (try? get("pidx", of: window).int32Value) == 1
            else { return false }
            guard let expectedTab else { return true }
            guard let active = try? property("acTa", of: window),
                (try? get("ID  ", of: active).stringValue) == expectedTab
            else { return false }
            if let expectedURL { return (try? get("URL ", of: active).stringValue) == expectedURL }
            return matchesTarget(try? get(field, of: active).stringValue)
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
