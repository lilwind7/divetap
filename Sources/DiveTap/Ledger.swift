import Darwin
import Foundation

struct Evidence: Codable {
    let check: Check
    let pid: Int32
    let launch: UInt64
}

/// A process generation and a WindowServer number. No title, URL or chat ID.
struct CodexWindow: Codable, Equatable {
    struct WorkProcess: Codable, Equatable {
        let pid: pid_t
        let launch: UInt64
    }

    let pid: pid_t
    let launch: UInt64
    let number: UInt32
    var work: WorkProcess?
    // Absent on old receipts, which may only return to signed Codex.
    var external: Bool?
    var chromeOrigin: ChromePosition?
    var workTabHash: String?
}

/// No user prose or answers are stored here. The app itself can retain both.
struct Ticket: Codable {
    let id: String
    let created: Double
    let store: String
    let floor: Int64
    let keyHash: String?
    let inputHash: String
    let scopeHash: String?
    let promptHash: String
    let fields: [String]
    let answerHash: String?
    let destinationHash: String?
    let evidence: Evidence?
    let browser: BrowserOutcome?
    var chromeStart: ChromeStart?
    var chromeTab: ChromeTab?  // Read completed pre-0.8 receipts.
    var journey: ChromeJourney?
    var landing: ChromeLanding?
    var row: Int64?
    var submission: String?
    var proof: Bool?
    var replyHash: String?
    var firstIncomplete: Double?
    // Local UI metadata only. Old receipts decode with no target and cannot
    // cause a window switch. Consume the target before activating the app.
    var returnTarget: CodexWindow?
    var focusOutcome: String?
    var marker: String { String(id.prefix(12)).uppercased() }

    init(_ request: Request, source: TaskSource, evidence: Evidence?, time: Double, browser: BrowserOutcome? = nil)
        throws
    {
        id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        created = time
        store = source.identity
        floor = try source.latest()
        keyHash = request.key.map(digest)
        inputHash = request.fingerprint
        scopeHash = request.scopeHash
        fields = request.fields
        answerHash = request.answerHash
        destinationHash = request.browser?.destination
        self.evidence = evidence
        self.browser = browser
        promptHash = digest(request.prompt(marker: String(id.prefix(12)).uppercased(), browserOutcome: browser))
    }

    mutating func bind(_ task: NativeTask) throws {
        guard task.id > floor, row == nil || row == task.id,
            submission == nil || submission == task.submission
        else { throw TaskStore.changed }
        row = task.id
        submission = task.submission
    }
}

/// Hold this lock for one call. flock is released by the kernel even if the client exits.
/// A ticket is committed *before* Return, so a killed MCP process can never silently resend.
final class Ledger {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/DiveTap")
    private static let problem = Problem(
        "ledger_unavailable",
        "Cannot safely read or save DiveTap's private receipts. Check ownership, permissions and available space.")
    private let lock: Int32
    private let url: URL
    private(set) var tickets: [Ticket]
    private static let day: Double = 86_400

    init(root: URL = Ledger.root, now: Double = Date().timeIntervalSince1970) throws {
        url = root.appendingPathComponent("receipts.json")
        do {
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { throw Self.problem }
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
            info.st_mode & 0o077 == 0
        else { throw Self.problem }
        let fd = open(
            root.appendingPathComponent("desktop.lock").path, O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600)
        guard fd >= 0 else { throw Self.problem }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Problem(
                "desktop_locked",
                "Another DiveTap call holds this desktop. Wait for its result. Do not send another task.")
        }
        do {
            if lstat(url.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
                    info.st_size <= 4_194_304
                else { throw Self.problem }
                let recorded = try JSONDecoder().decode([Ticket].self, from: Data(contentsOf: url))
                tickets = recorded.filter { now - $0.created < Self.day }
            } else if errno == ENOENT {
                tickets = []
            } else {
                throw Self.problem
            }
        } catch {
            close(fd)
            throw Self.problem
        }
        lock = fd
    }

    deinit { close(lock) }

    func previous(_ request: Request, now: Double) throws -> Ticket? {
        // A changed assertion must never turn a retry into a second action.
        func compatible(_ ticket: Ticket) throws -> Ticket {
            guard ticket.destinationHash == request.browser?.destination else {
                throw Problem(
                    "check_conflict",
                    "This step has a different landing check. Read its original receipt. Do not repeat the navigation."
                )
            }
            guard ticket.answerHash == request.answerHash else {
                throw Problem(
                    "check_conflict",
                    "This step has a different answer check. Read the original receipt instead of repeating the action."
                )
            }
            return ticket
        }
        if let key = request.key {
            let token = digest(key)
            guard let found = tickets.last(where: { $0.keyHash == token }) else { return nil }
            // A collision must neither return another thread's result nor
            // silently turn a possible retry into a second desktop action.
            guard found.scopeHash == request.scopeHash else {
                throw Problem(
                    "key_unavailable",
                    "This key is unavailable here. No task sent. Recover the original step in its own chat. Do not retry an uncertain action."
                )
            }
            guard found.inputHash == request.fingerprint else {
                throw Problem(
                    "key_conflict",
                    "This key already identifies different input. Inspect the original result or choose a new key for a separate step."
                )
            }
            return try compatible(found)
        }
        return try tickets.last {
            $0.keyHash == nil && $0.scopeHash == request.scopeHash && $0.inputHash == request.fingerprint
                && now - $0.created < 90
        }.map(compatible)
    }

    func continuation(_ id: String, scope: String, confirmation: String? = nil) throws -> (ChromeTab, String?) {
        guard let ticket = try? ticket(id, scope: scope) else { throw BrowserPicker.referenceUnavailable }
        if let landing = ticket.landing {
            guard let tab = landing.tab else { throw BrowserPicker.expired }
            if landing.needsConfirmation || confirmation != nil {
                guard let confirmation, confirmation == landing.address else { throw BrowserPicker.targetChanged }
            }
            return (tab, landing.address)
        }
        guard confirmation == nil, let tab = ticket.chromeTab else { throw BrowserPicker.expired }
        return (tab, nil)
    }

    func ticket(_ id: String, scope: String) throws -> Ticket {
        guard let found = tickets.last(where: { $0.id == id && $0.scopeHash == scope }) else {
            throw Problem(
                "unknown_id", "No matching receipt in this chat within 24 hours. Do not repeat the action.")
        }
        return found
    }

    func ticket(key: String, scope: String) throws -> Ticket {
        let token = digest(try Request.validKey(key))
        guard let found = tickets.last(where: { $0.keyHash == token && $0.scopeHash == scope }) else {
            throw Problem(
                "unknown_key", "No matching step key in this chat within 24 hours. Do not repeat the action.")
        }
        return found
    }

    func save(_ ticket: Ticket) throws {
        if let i = tickets.firstIndex(where: { $0.id == ticket.id }) {
            tickets[i] = ticket
        } else {
            guard tickets.count < 2000 else { throw Self.problem }
            tickets.append(ticket)
        }
        do {
            let data = try JSONEncoder().encode(tickets)
            guard data.count <= 4_194_304 else { throw Self.problem }
            try data.write(to: url, options: .atomic)
            guard chmod(url.path, 0o600) == 0 else { throw Self.problem }
        } catch { throw Self.problem }
    }
}
