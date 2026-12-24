import Foundation

/// Exact, local-only selectors. Never infer a different origin from a page
/// title or compare addresses by prefix. Path, query and fragment matter.
enum BrowserTarget: Equatable {
    case url(String)
    case title(String)

    static func address(_ value: String) -> String? {
        guard value.utf16.count <= 4096, value.isSafeLine,
            !value.contains(where: { $0.isWhitespace || $0 == "\\" }),
            var parts = URLComponents(string: value),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil,
            parts.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        parts.scheme = scheme
        parts.host = host
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.url?.absoluteString
    }

    func matches(_ candidate: String?) -> Bool {
        guard let candidate else { return false }
        switch self {
        case .url(let url): return Self.address(candidate) == url
        case .title(let title): return candidate == title
        }
    }

    static func singleURL(in text: String) -> BrowserTarget? {
        guard text.localizedCaseInsensitiveContains("http"),
            let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        let found = finder.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard found.count == 1, let match = found.first, let range = Range(match.range, in: text),
            let url = address(String(text[range]))
        else { return nil }
        return .url(url)
    }
}

struct BrowserIntent {
    static let chrome = "com.google.Chrome"
    static let safari = "com.apple.Safari"
    static let known: Set<String> = [
        chrome, safari, "com.microsoft.edgemac", "org.chromium.Chromium", "com.brave.Browser",
        "org.mozilla.firefox", "com.apple.SafariTechnologyPreview", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera",
    ]

    /// A nil bundle means the system default handler for HTTPS.
    let bundle: String?
    let target: BrowserTarget?
    let required: Bool
    var from: String?
    // Resolved by Runner against this client's completed receipts only.
    var pinned: ChromeTab?
    var destination: String?
    var confirmation: String?
    var landingAddress: String?

    static func parse(
        _ args: Object, task: String, focusApp: String?, reuse: Bool?
    ) throws -> BrowserIntent? {
        var intent = try parseSelector(args, task: task, focusApp: focusApp, reuse: reuse)
        if args["browser_confirm_url"] != nil {
            guard intent?.from != nil, let url = BrowserTarget.address(try args.string("browser_confirm_url"))
            else {
                throw Problem.invalid("Use browser_confirm_url with a candidate receipt and an exact HTTP(S) URL.")
            }
            intent?.confirmation = digest(url)
        }
        if args["browser_destination_origin"] != nil {
            let raw = try args.string("browser_destination_origin")
            guard args["mode"] as? String == "act", intent?.required == true,
                focusApp == nil || focusApp == chrome, let url = BrowserTarget.address(raw),
                let parts = URLComponents(string: url), parts.path == "/", parts.query == nil,
                parts.fragment == nil,
                let origin = ChromeTab.origin(url)
            else {
                throw Problem.invalid(
                    "Use browser_destination_origin with act, an explicit Chrome selector and an HTTP(S) origin without path, query or fragment."
                )
            }
            intent = BrowserIntent(
                bundle: chrome, target: intent?.target, required: true,
                from: intent?.from, destination: origin, confirmation: intent?.confirmation)
        }
        return intent
    }

    private static func parseSelector(
        _ args: Object, task: String, focusApp: String?, reuse: Bool?
    ) throws -> BrowserIntent? {
        let selectors = ["browser_url", "browser_title", "browser_from"].filter { args[$0] != nil }
        let required = !selectors.isEmpty
        guard !(required && reuse == false), selectors.count <= 1 else {
            throw Problem.invalid("Use one browser_url, browser_title or browser_from with browser reuse enabled.")
        }
        if args["browser_from"] != nil {
            let id = try args.string("browser_from")
            guard id.matches(#"\A[0-9a-f]{32}\z"#), focusApp == nil || focusApp == chrome else {
                throw Problem.invalid("Use browser_from with a Chrome receipt ID and no other browser.")
            }
            return BrowserIntent(bundle: chrome, target: nil, required: true, from: id)
        }
        if let focusApp, !known.contains(focusApp) {
            guard !required, reuse != true else {
                throw Problem.invalid(
                    "Choose a supported browser for focus_app or omit it to use the default browser.")
            }
            return nil
        }
        guard reuse != false else { return nil }
        // A path or host such as /safari is not a browser preference.
        let words = task.replacingOccurrences(
            of: #"(?i)https?://[^\s，。！？]+"#, with: " ", options: .regularExpression)
        let chromeNamed = words.matches(#"(?i)(?<![a-z0-9])Chrome(?![a-z0-9])"#)
        let safariNamed = words.matches(#"(?i)(?<![a-z0-9])Safari(?![a-z0-9])"#)
        let named = chromeNamed == safariNamed ? nil : (chromeNamed ? chrome : safari)
        let explicit = focusApp != nil || required || reuse == true
        let mentionsBrowser = words.matches(#"(?i)\bbrowser\b|浏览器|网页|标签页"#)
        let directVisit = task.matches(
            #"(?i)(?:\b(?:open|visit|inspect|check|read|view|look at|browse|navigate to|go to)\s+|(?:打开|访问|浏览|前往|查看|看看|检查)\s*)https?://"#
        )
        guard explicit || named != nil || mentionsBrowser || directVisit else { return nil }
        let target: BrowserTarget?
        if args["browser_url"] != nil {
            guard let address = BrowserTarget.address(try args.string("browser_url")) else {
                throw Problem.invalid("browser_url must be a complete HTTP(S) URL without credentials.")
            }
            target = .url(address)
        } else if args["browser_title"] != nil {
            let title = try args.string("browser_title")
            guard title.utf16.count <= 512 else { throw Problem.invalid("Choose a shorter tab title.") }
            target = .title(title)
        } else {
            target = BrowserTarget.singleURL(in: task)
        }
        let readOnly = args["mode"] as? String != "act"
        return BrowserIntent(
            bundle: focusApp ?? named, target: target, required: required || (readOnly && target != nil))
    }

    func instruction(_ outcome: BrowserOutcome?, observe: Bool) -> String {
        if !observe && (outcome == .tab || required) {
            return
                " Start on the selected tab. Do not open another tab yourself. If the requested action redirects or opens a tab or window, stop there. Only report the visible result. Never interact with the destination."
        }
        if from != nil {
            return
                " The original Chrome tab is selected. Its URL or title may have changed. Stay in this tab. Never open another tab or window. If the page is unexpected, stop and ask."
        }
        if outcome == .tab || required {
            return
                " The requested browser tab is already selected. Work in place. Do not open another tab or window."
        }
        if observe {
            return " Inspect the existing browser page only. Never open a tab or window."
        }
        let window =
            outcome == .window
            ? "Stay in the existing browser window. Never open a new window."
            : "Use an existing browser window if one is open."
        return
            " \(window) Check open tabs across windows first. Reuse the matching tab. Only if absent and navigation is requested, use one new tab. Never replace an unrelated tab."
    }
}

enum BrowserOutcome: String, Codable {
    case tab = "tab_reused"
    case window = "window_reused"
}
