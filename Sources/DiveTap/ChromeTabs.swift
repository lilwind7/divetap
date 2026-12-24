import AppKit
import ApplicationServices

/// Chrome's native IDs survive tab reordering. Returning to a reading tab
/// requires neither its URL nor its title.
struct ChromePosition: Codable, Equatable {
    let window: String
    let tab: String
}

/// Chrome's index property can count auxiliary windows omitted by its
/// scriptable window list. An index alone can neither identify nor veto a tab.
enum ChromeFront {
    static func matches(_ expected: String?, first: String?) throws -> Bool {
        guard let expected, !expected.isEmpty, let first, !first.isEmpty else { throw BrowserPicker.unreadable }
        return expected == first
    }

    static func check(expected: String?, first: String?, index: Int32, focused: () throws -> Bool) throws {
        guard try matches(expected, first: first) else { throw BrowserPicker.windowChanged }
        if index == 1 { return }
        guard index > 1, try focused() else { throw BrowserPicker.windowUnverified }
    }

    // The Apple Event type 'qdrt' is a native QuickDraw Rect: top, left,
    // bottom, right. Copy into aligned storage, including on secondary screens.
    static func bounds(_ data: Data) -> CGRect? {
        guard data.count == 8 else { return nil }
        var edges = [Int16](repeating: 0, count: 4)
        _ = edges.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        let v = edges.map(Int.init)
        guard v[2] > v[0], v[3] > v[1] else { return nil }
        return CGRect(x: v[1], y: v[0], width: v[3] - v[1], height: v[2] - v[0])
    }
}

/// Chrome tab IDs survive navigation and reordering, but may be recycled
/// after a browser restart. Bind the ID to the process generation and origin.
struct ChromeTab: Codable, Equatable {
    let process: CodexWindow.WorkProcess
    let idHash: String
    let originHash: String

    init?(process: CodexWindow.WorkProcess, id: String, address: String?) {
        guard !id.isEmpty, let address, let origin = Self.origin(address) else { return nil }
        self.process = process
        idHash = digest(id)
        originHash = origin
    }

    static func origin(_ address: String) -> String? {
        guard let url = BrowserTarget.address(address),
            let parts = URLComponents(string: url), let scheme = parts.scheme, let host = parts.host
        else { return nil }
        return digest("\(scheme)\n\(host)\n\(parts.port ?? 0)")
    }
}

enum ChromeStart: Codable {
    case selected(ChromeTab)
    case window(ChromeTab)
    // An ordinary visit may need a new tab. Do not pin the unrelated tab
    // initially in front. Only accept the requested address after completion.
    case visit(CodexWindow.WorkProcess, addressHash: String)

}

/// One retry budget shared by lookup and the pre-Return checks of this selection.
/// Rebuild the read event for a fresh reply ID. Never replay a selection write.
final class ChromeEvents {
    typealias Descriptor = NSAppleEventDescriptor
    private(set) var retried = false

    func perform(read: Bool, _ attempt: () throws -> Descriptor) throws -> Descriptor? {
        while true {
            let status: Int
            do {
                let reply = try attempt()
                let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
                if code == 0 {
                    let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
                    guard !read || result != nil else { throw BrowserPicker.unreadable }
                    return result
                }
                status = Int(code)
            } catch let problem as Problem {
                throw problem
            } catch {
                status = (error as NSError).code
            }
            guard read else { throw BrowserPicker.selectionFailed }
            if status == errAENoSuchObject { throw BrowserPicker.objectGone }
            guard status == errAETimeout else { throw BrowserPicker.unreadable }
            guard !retried else { throw BrowserPicker.readTimeout }
            retried = true
        }
    }
}

/// Receipt continuations bind to an origin. An explicit selector remains exact,
/// even if the browser happens to reuse the same tab ID.
enum ChromeGuard {
    case follow(ChromeTab, address: String? = nil)
    case exact(BrowserTarget)
    case unchanged(String)

    func check(id: String, value: String) throws {
        switch self {
        case .follow(let pin, let address):
            guard digest(id) == pin.idHash else { throw BrowserPicker.tabChanged }
            guard ChromeTab(process: pin.process, id: id, address: value) == pin else {
                throw BrowserPicker.originChanged
            }
            if let address, BrowserTarget.address(value).map(digest) != address {
                throw BrowserPicker.targetChanged
            }
        case .exact(let target):
            guard target.matches(value) else { throw BrowserPicker.targetChanged }
        case .unchanged(let url):
            guard url == value else { throw BrowserPicker.targetChanged }
        }
    }
}

/// Share a single fresh lookup across discovery, activation and both preflight
/// checks. Only read-only closures belong here. Never replay focus or submission.
final class ChromeRecovery {
    private var used = false

    func read<T>(_ lookup: () throws -> T) throws -> T {
        do {
            return try lookup()
        } catch let error as Problem where error == BrowserPicker.objectGone && !used {
            used = true
            pump(0.06)
            return try lookup()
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
    private let events = ChromeEvents()
    var deliver: (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor = {
        try $0.sendEvent(options: [.waitForReply, .neverInteract], timeout: 0.35)
    }

    init?(_ app: NSRunningApplication) {
        guard app.bundleIdentifier == BrowserIntent.chrome else { return nil }
        let target = Descriptor(processIdentifier: app.processIdentifier)
        guard AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr
        else { return nil }
        self.app = app
        destination = target
    }

    private struct Hit {
        let windowID: Descriptor
        let tab: Int
        var discoveryID: String?
        var discoveryURL: String?
    }

    private struct Plan {
        let windowID: Descriptor
        let tabIndex: Int?
        var binding: (id: String, rule: ChromeGuard)?
        var start: ChromeStart?
        var discoveredTitle: String?
    }

    private func activeID(_ window: Descriptor) throws -> String {
        let active = try property("acTa", of: window)
        guard let id = try get("ID  ", of: active).stringValue, !id.isEmpty else { throw BrowserPicker.unreadable }
        return digest(id)
    }

    private func firstWindowID() throws -> Descriptor {
        let first = try specifier("cwin", by: "indx", value: Descriptor(int32: 1))
        return try get("ID  ", of: first)
    }

    private func checkFront(_ id: Descriptor, window: Descriptor) throws {
        try ChromeFront.check(
            expected: id.stringValue, first: firstWindowID().stringValue,
            index: get("pidx", of: window).int32Value
        ) {
            let rect = try get("pbnd", of: window)
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.2)
            guard rect.descriptorType == code("qdrt"), let frame = ChromeFront.bounds(rect.data),
                let focused = root.element("FocusedWindow") ?? root.element("MainWindow"),
                focused.string("Subrole") == "AXStandardWindow", !focused.flag("Modal"),
                focused.read("Minimized") as? Bool == false, focused.windowFrame == frame,
                let windows = root.read("Windows") as? [AX]
            else { return false }
            let peers = windows.filter { $0.string("Subrole") == "AXStandardWindow" && $0.windowFrame == frame }
            guard peers.count == 1, CFEqual(peers[0], focused) else { return false }
            // The cross-check takes several reads. Reject a switch during them.
            return try ChromeFront.matches(id.stringValue, first: firstWindowID().stringValue)
        }
    }

    func position() throws -> ChromePosition {
        let id = try firstWindowID()
        guard let raw = id.stringValue, !raw.isEmpty else { throw BrowserPicker.unreadable }
        let window = try specifier("cwin", by: "ID  ", value: id)
        guard try usable(window) else { throw BrowserPicker.windowChanged }
        let tab = try activeID(window)
        try checkFront(id, window: window)
        guard try activeID(window) == tab else { throw BrowserPicker.tabChanged }
        return ChromePosition(window: digest(raw), tab: tab)
    }

    // Return only from the known work tab. A manual switch to a third tab
    // wins. Never navigate or use a substitute, even at the same address.
    func restore(_ origin: ChromePosition, from workTab: String) throws -> Bool {
        let current = try position()
        if current == origin { return false }
        guard current.tab == workTab else { throw BrowserPicker.tabChanged }
        let windows = try get("ID  ", of: all("cwin"))
        guard windows.descriptorType == typeAEList, windows.numberOfItems > 0 else {
            throw BrowserPicker.windowChanged
        }
        for i in 1...windows.numberOfItems {
            guard let id = windows.atIndex(i), let raw = id.stringValue, digest(raw) == origin.window else {
                continue
            }
            let window = try specifier("cwin", by: "ID  ", value: id)
            guard try usable(window) else { throw BrowserPicker.windowChanged }
            if current.window == origin.window {
                let ids = try get("ID  ", of: all("CrTb", in: window))
                guard ids.descriptorType == typeAEList, ids.numberOfItems > 0,
                    let index = (1...ids.numberOfItems).first(where: {
                        ids.atIndex($0)?.stringValue.map(digest) == origin.tab
                    })
                else { throw BrowserPicker.tabChanged }
                let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(index)), in: window)
                guard try position() == current, try get("ID  ", of: tab).stringValue.map(digest) == origin.tab
                else { throw BrowserPicker.tabChanged }
                try setIndex(.tab, index, of: window)
            } else {
                guard try activeID(window) == origin.tab, try position() == current else {
                    throw BrowserPicker.windowChanged
                }
                try setIndex(.window, 1, of: window)
            }
            guard try until(0.3, condition: { try position() == origin }) else {
                throw BrowserPicker.selectionFailed
            }
            return true
        }
        throw BrowserPicker.windowChanged
    }

    // Only native IDs, including minimized normal windows, so making an
    // existing tab visible cannot turn it into a newly opened tab.
    func inventory() throws -> Set<String> {
        try tabLayout().ids
    }

    func tabLayout() throws -> (ids: Set<String>, counts: [Int]) {
        var counts = [Int]()
        let deadline = clockNow() + 0.6
        let windows = try get("ID  ", of: all("cwin"))
        guard windows.descriptorType == typeAEList, windows.numberOfItems > 0 else {
            throw BrowserPicker.unreadable
        }
        var ids = Set<String>()
        for i in 1...windows.numberOfItems {
            guard clockNow() < deadline, let id = windows.atIndex(i) else { throw BrowserPicker.unreadable }
            let window = try specifier("cwin", by: "ID  ", value: id)
            guard let mode = try get("mode", of: window).stringValue else { throw BrowserPicker.unreadable }
            if mode == "incognito" { continue }
            guard mode == "normal" else { throw BrowserPicker.unreadable }
            let tabs = try get("ID  ", of: all("CrTb", in: window))
            guard tabs.descriptorType == typeAEList, tabs.numberOfItems > 0 else { throw BrowserPicker.unreadable }
            counts.append(tabs.numberOfItems)
            for j in 1...tabs.numberOfItems {
                guard let raw = tabs.atIndex(j)?.stringValue, !raw.isEmpty, ids.insert(digest(raw)).inserted
                else { throw BrowserPicker.unreadable }
            }
        }
        return (ids, counts.sorted())
    }

    func activeTab(_ process: CodexWindow.WorkProcess) throws -> (ChromeTab, String)? {
        let windowID = try firstWindowID()
        let window = try specifier("cwin", by: "ID  ", value: windowID)
        guard try usable(window) else { return nil }
        let tab = try property("acTa", of: window)
        guard let id = try get("ID  ", of: tab).stringValue,
            try !get("ldng", of: tab).booleanValue,
            let raw = try get("URL ", of: tab).stringValue, let url = BrowserTarget.address(raw),
            let anchor = ChromeTab(process: process, id: id, address: url),
            try get("ID  ", of: tab).stringValue == id
        else { return nil }
        try checkFront(windowID, window: window)
        return (anchor, digest(url))
    }

    private func locate(
        _ intent: BrowserIntent, process: CodexWindow.WorkProcess?, deadline: Double, recovery: ChromeRecovery
    ) throws -> Plan {
        // Retry the same read, never restart candidate selection against a
        // potentially different list of tabs with an identical URL.
        func get(_ field: String, of parent: Descriptor) throws -> Descriptor {
            try recovery.read { try self.get(field, of: parent) }
        }
        let pin = intent.pinned
        let windows = try get("ID  ", of: all("cwin"))
        guard windows.descriptorType == typeAEList else { throw BrowserPicker.unreadable }
        guard windows.numberOfItems > 0 else { throw BrowserPicker.unavailable }
        var first: Descriptor?
        var matches = [Hit]()
        var selected: Hit?
        let field: String
        if pin != nil {
            field = "ID  "
        } else if case .titleContains = intent.target {
            field = "pnam"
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
            guard clockNow() < deadline, let id = windows.atIndex(position) else { throw BrowserPicker.unreadable }
            let window = try specifier("cwin", by: "ID  ", value: id)
            // Check mode before ever asking for tab metadata. Bind subsequent
            // requests by window ID so a reorder cannot change their scope.
            guard try recovery.read({ try usable(window) }) else { continue }
            if first == nil { first = id }
            guard intent.target != nil || pin != nil else { break }
            let values = try get(field, of: all("CrTb", in: window))
            // An incomplete inventory cannot establish that a tab is absent.
            guard values.descriptorType == typeAEList, values.numberOfItems > 0 else {
                throw BrowserPicker.unreadable
            }
            for index in 1...values.numberOfItems where matchesTarget(values.atIndex(index)?.stringValue) {
                var hit = Hit(windowID: id, tab: index)
                if intent.target?.discovery == true {
                    guard clockNow() < deadline else { throw BrowserPicker.unreadable }
                    let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(index)), in: window)
                    guard let raw = try get("ID  ", of: tab).stringValue, !raw.isEmpty,
                        let scanned = try get(field, of: tab).stringValue, matchesTarget(scanned),
                        let url = try field == "URL " ? scanned : get("URL ", of: tab).stringValue,
                        try get("ID  ", of: tab).stringValue == raw
                    else { throw BrowserPicker.tabChanged }
                    guard intent.matchesResource(url) else { continue }
                    hit.discoveryID = raw
                    hit.discoveryURL = digest(url)
                    if !matches.isEmpty { throw BrowserPicker.ambiguous }
                }
                // A partial title never breaks a tie in favor of the active tab.
                if intent.target?.discovery != true, position == 1, try get("acTI", of: window).int32Value == index
                {
                    selected = hit
                }
                matches.append(hit)
            }
            if selected != nil { break }
        }
        if pin != nil, matches.isEmpty { throw BrowserPicker.expired }
        let hit = try BrowserPicker.candidate(matches, current: selected, required: intent.required)
        guard let windowID = hit?.windowID ?? first else { throw BrowserPicker.unavailable }
        let window = try specifier("cwin", by: "ID  ", value: windowID)
        guard try recovery.read({ try usable(window) }) else { throw BrowserPicker.windowChanged }
        var plan = Plan(windowID: windowID, tabIndex: hit?.tab)
        if let hit {
            let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(hit.tab)), in: window)
            guard let id = try get("ID  ", of: tab).stringValue, !id.isEmpty,
                let value = try get(field, of: tab).stringValue
            else { throw BrowserPicker.unreadable }
            let url = try field == "URL " ? value : get("URL ", of: tab).stringValue
            let rule: ChromeGuard
            if let pin {
                guard let url else { throw BrowserPicker.unreadable }
                rule = .follow(pin, address: intent.landingAddress)
                try rule.check(id: id, value: url)
            } else if let target = intent.target, target.discovery {
                guard target.matches(value), let process, let url, id == hit.discoveryID,
                    digest(url) == hit.discoveryURL,
                    let address = BrowserTarget.address(url),
                    let anchor = ChromeTab(process: process, id: id, address: address)
                else { throw BrowserPicker.targetChanged }
                // Freeze the precise observed title and URL for both preflights.
                if field == "pnam" { plan.discoveredTitle = value }
                rule = .follow(anchor, address: digest(address))
            } else if let target = intent.target {
                rule = .exact(target)
                try rule.check(id: id, value: value)
            } else {
                throw BrowserPicker.unreadable
            }
            guard try get("ID  ", of: tab).stringValue == id else { throw BrowserPicker.tabChanged }
            plan.binding = (id, rule)
            if let process, let anchor = ChromeTab(process: process, id: id, address: url) {
                plan.start = .selected(anchor)
            }
        } else if let process {
            if case .url(let url) = intent.target {
                plan.start = .visit(process, addressHash: digest(url))
            } else {
                let active = try property("acTa", of: window)
                guard let id = try get("ID  ", of: active).stringValue, !id.isEmpty,
                    let url = try get("URL ", of: active).stringValue
                else { throw BrowserPicker.unreadable }
                plan.binding = (id, .unchanged(url))
                if let anchor = ChromeTab(process: process, id: id, address: url) {
                    plan.start = .window(anchor)
                }
            }
        }
        return plan
    }

    // Rebuild descriptors from the original window ID on every read. A stale
    // reference never permits a different window or a same-URL replacement.
    private func confirm(_ plan: Plan) throws {
        let window = try specifier("cwin", by: "ID  ", value: plan.windowID)
        guard !app.isTerminated, !app.isHidden, try usable(window)
        else { throw BrowserPicker.windowChanged }
        try checkFront(plan.windowID, window: window)
        guard let (expected, rule) = plan.binding else { return }
        let active = try property("acTa", of: window)
        guard let id = try get("ID  ", of: active).stringValue else { throw BrowserPicker.unreadable }
        guard id == expected else { throw BrowserPicker.tabChanged }
        let field: String
        if let title = plan.discoveredTitle, try get("pnam", of: active).stringValue != title {
            throw BrowserPicker.targetChanged
        }
        if case .exact(.title) = rule { field = "pnam" } else { field = "URL " }
        guard let value = try get(field, of: active).stringValue else { throw BrowserPicker.unreadable }
        try rule.check(id: id, value: value)
        // A switch can occur during any property read, even without a timeout.
        try checkFront(plan.windowID, window: window)
        guard try get("ID  ", of: active).stringValue == expected else { throw BrowserPicker.tabChanged }
    }

    func select(_ intent: BrowserIntent) throws -> BrowserSelection {
        let deadline = clockNow() + 2
        let pid = app.processIdentifier
        let process = (try? MacDesktop().startTime(pid)).map { CodexWindow.WorkProcess(pid: pid, launch: $0) }
        if let pin = intent.pinned, pin.process != process { throw BrowserPicker.expired }
        let recovery = ChromeRecovery()
        let plan = try locate(intent, process: process, deadline: deadline, recovery: recovery)
        let window = try specifier("cwin", by: "ID  ", value: plan.windowID)
        if let index = plan.tabIndex, let binding = plan.binding,
            try recovery.read({ try get("acTI", of: window).int32Value }) != index
        {
            let tab = try specifier("CrTb", by: "indx", value: Descriptor(int32: Int32(index)), in: window)
            guard try recovery.read({ try get("ID  ", of: tab).stringValue }) == binding.id else {
                throw BrowserPicker.tabChanged
            }
            try setIndex(.tab, index, of: window)
        }
        // Never raise a window that is already first just because pidx disagrees.
        if try !recovery.read({
            try ChromeFront.matches(plan.windowID.stringValue, first: firstWindowID().stringValue)
        }) {
            try setIndex(.window, 1, of: window)
        }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.2)
        if !root.flag("Frontmost") { _ = app.activate(options: []) }
        let choice = BrowserSelection(
            outcome: plan.tabIndex == nil ? .window : .tab, app: app, chrome: plan.start
        ) {
            try recovery.read { try confirm(plan) }
            return true
        }
        // Allow Chrome's activation to settle before composing. Once selected,
        // either pre-Return check vetoes a real change immediately.
        var stableSince: Double?
        var failure = BrowserPicker.selectionFailed
        let ready = try until(0.65) {
            if root.flag("Frontmost") {
                do {
                    try choice.confirm()
                    if let stableSince { return clockNow() - stableSince >= 0.04 }
                    stableSince = clockNow()
                    return false
                } catch let error as Problem
                    where error == BrowserPicker.windowChanged || error == BrowserPicker.tabChanged
                    || error == BrowserPicker.windowUnverified
                {
                    failure = error
                }
            } else {
                failure = BrowserPicker.selectionFailed
            }
            stableSince = nil
            return false
        }
        guard ready else { throw failure }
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
        guard let value = try send(property(name, of: parent)) else { throw BrowserPicker.unreadable }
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
        try events.perform(read: value == nil) {
            guard !app.isTerminated else { throw BrowserPicker.unavailable }
            let event = Descriptor(
                eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(value == nil ? kAEGetData : kAESetData),
                targetDescriptor: destination, returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
            if let value { event.setParam(value, forKeyword: AEKeyword(keyAEData)) }
            return try deliver(event)
        }
    }
}
