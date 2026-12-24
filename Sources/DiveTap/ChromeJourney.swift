import AppKit

/// One dispatch, not a browsing history. Only a digest of the set survives
/// between dispatch and collection. Chrome scripting exposes no opener ID.
struct ChromeJourney: Codable {
    let inventory: String?
    let destination: String?
    let acting: Bool

    static func fingerprint(_ ids: Set<String>) -> String {
        digest(ids.sorted().joined(separator: "\n"))
    }

    func resolve(_ start: ChromeStart, _ page: ChromePage) -> ChromeLanding {
        guard page.tab.process == start.process else { return .unavailable }
        let source: ChromeTab
        switch start {
        case .visit(_, let address):
            return address == page.address ? .init(.visit, page.tab) : .init(.unexpected)
        case .window(let original), .selected(let original): source = original
        }
        let same = source.idHash == page.tab.idHash
        if let inventory {
            guard let ids = page.ids, ids.contains(source.idHash), ids.contains(page.tab.idHash),
                Self.fingerprint(same ? ids : ids.subtracting([page.tab.idHash])) == inventory
            else { return .init(.ambiguous) }
        } else if !same {
            return .init(.unavailable)
        }
        if let destination, destination != page.tab.originHash { return .init(.unexpected) }
        if same && source == page.tab { return .init(.sameTab, page.tab) }
        guard acting else { return .init(.unexpected) }
        if case .window = start {
            // An in-app search can open its result in a new tab. A window
            // alone cannot authorize it. Offer only a candidate, and only
            // when the inventory above proves this is the sole new tab.
            guard !same, inventory != nil, destination == nil else { return .init(.unexpected) }
        }
        // Bind the first follow-up to the entire observed URL, even when the
        // caller only knew the destination origin before an SSO redirect.
        return ChromeLanding(
            same ? .crossOrigin : .newTab, page.tab, address: page.address,
            needsConfirmation: destination == nil)
    }
}

struct ChromePage: Equatable {
    let tab: ChromeTab
    let address: String
    let ids: Set<String>?
}

struct ChromeLanding: Codable {
    enum Kind: String, Codable {
        case sameTab = "same_tab"
        case crossOrigin = "cross_origin"
        case newTab = "new_tab"
        case visit
        case ambiguous
        case unexpected = "unexpected_destination"
        case unavailable
    }

    let kind: Kind
    let tab: ChromeTab?
    let address: String?
    let needsConfirmation: Bool

    init(_ kind: Kind, _ tab: ChromeTab? = nil, address: String? = nil, needsConfirmation: Bool = false) {
        self.kind = kind
        self.tab = tab
        self.address = address
        self.needsConfirmation = needsConfirmation
    }

    // An independently confirmed site authorizes only the exact address
    // captured on arrival. ChromeGuard rechecks that digest through dispatch.
    func verified(_ confirmation: BrowserConfirmation?) throws -> (ChromeTab, String?) {
        guard let tab else { throw BrowserPicker.expired }
        switch confirmation {
        case .origin(let hash):
            guard needsConfirmation, kind == .crossOrigin || kind == .newTab,
                address != nil, hash == tab.originHash
            else { throw BrowserPicker.targetChanged }
        case .address(let hash):
            guard hash == address else { throw BrowserPicker.targetChanged }
        case nil:
            guard !needsConfirmation else { throw BrowserPicker.targetChanged }
        }
        return (tab, address)
    }

    static let unavailable = ChromeLanding(.unavailable)
}

extension ChromeStart {
    var process: CodexWindow.WorkProcess {
        switch self {
        case .selected(let tab), .window(let tab): return tab.process
        case .visit(let browser, _): return browser
        }
    }

    private func reader() -> ChromeTabs? {
        guard let app = NSRunningApplication(processIdentifier: process.pid),
            app.bundleIdentifier == BrowserIntent.chrome, !app.isTerminated, !app.isHidden,
            (try? MacDesktop().startTime(process.pid)) == process.launch
        else { return nil }
        return ChromeTabs(app)
    }

    func begin(_ request: Request) -> ChromeJourney {
        let ids: Set<String>?
        switch self {
        case .visit: ids = nil
        case .selected(let source), .window(let source):
            if case .window = self, request.mode != "act" {
                ids = nil
            } else if let before = try? reader()?.inventory(), before.contains(source.idHash) {
                ids = before
            } else {
                ids = nil
            }
        }
        return ChromeJourney(
            inventory: ids.map(ChromeJourney.fingerprint),
            destination: request.browser?.destination, acting: request.mode == "act")
    }

    func completed(_ journey: ChromeJourney) -> ChromeLanding {
        guard let chrome = reader() else { return .unavailable }
        return Self.settle(expected: journey.destination) {
            guard let (tab, address) = try chrome.activeTab(process) else { return nil }
            let ids = journey.inventory == nil ? nil : try chrome.inventory()
            return ChromePage(tab: tab, address: address, ids: ids)
        }.map { journey.resolve(self, $0) } ?? .unavailable
    }

    // Ignore loading/blank pages and require consecutive identical samples.
    // Only retry reads. A later navigation is caught again before Return.
    static func settle(expected: String?, _ read: () throws -> ChromePage?) -> ChromePage? {
        let deadline = clockNow() + 1.5
        var last: ChromePage?
        var stable: ChromePage?
        repeat {
            let page = try? read()
            stable = page == last ? page : nil
            // A sign-in relay may look stable while it awaits a redirect.
            if let stable, expected == nil || stable.tab.originHash == expected { return stable }
            last = page
            pump(0.12)
        } while clockNow() < deadline
        return stable
    }
}
