import AppKit
import CryptoKit
import Foundation

typealias Object = [String: Any]
let version = "0.12.1"  // Keep in sync with tagged builds.

func digest(_ string: String) -> String {
    SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}

func encode(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject(value),
        let data = try? JSONSerialization.data(
            withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return #"{"status":"error","code":"encoding_failed"}"# }
    return String(decoding: data, as: UTF8.self)
}

struct Problem: Error, Equatable {
    let code: String
    let message: String

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    static func invalid(_ message: String) -> Self { Problem("invalid_arguments", message) }

    var output: Object {
        var data: Object = ["status": "error", "code": code, "message": message, "verified": false]
        // Only pre-commit errors can make a definitive no-send claim.
        if code.hasPrefix("browser_")
            || ["screen_locked", "desktop_unavailable", "editor_unavailable", "existing_draft"].contains(code)
        {
            data["sent"] = false
        }
        return data
    }

    // A run that fails before commit has no new receipt. An older request
    // with a conflicting key, or an interrupted transport, is a different case.
    var runFailure: Object {
        var data = output
        guard
            data["sent"] as? Bool == false
                || ["invalid_arguments", "missing_context", "focus_lost", "focus_app_unavailable"].contains(code)
        else { return data }
        data["sent"] = false
        data["next"] =
            "No new receipt. Do not poll divetap_result for this attempt. Resolve the cause before proceeding."
        return data
    }
}

func clockNow() -> Double { ProcessInfo.processInfo.systemUptime }

func pump(_ seconds: Double) {
    guard seconds > 0 else { return }
    let deadline = Date(timeIntervalSinceNow: seconds)
    if let app = NSApp {
        while Date() < deadline,
            let event = app.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true)
        {
            app.sendEvent(event)
        }
        app.updateWindows()
    } else {
        RunLoop.current.run(until: deadline)
    }
}

@discardableResult
func until(_ seconds: Double, condition: () throws -> Bool) rethrows -> Bool {
    let end = clockNow() + seconds
    repeat {
        if try condition() { return true }
        pump(min(0.025, end - clockNow()))
    } while clockNow() < end
    return try condition()
}

extension Dictionary where Key == String, Value == Any {
    func allow(_ allowed: Set<String>) throws {
        guard Set(keys).isSubset(of: allowed) else {
            throw Problem.invalid("Unknown argument. See divetap help or the MCP tool schema.")
        }
    }

    func string(_ key: String, default fallback: String? = nil) throws -> String {
        if self[key] == nil, let fallback { return fallback }
        guard let value = self[key] as? String, !value.isEmpty,
            value == value.trimmingCharacters(in: .whitespacesAndNewlines),
            value.isSafeLine
        else {
            throw Problem.invalid(
                "\(key) must be a nonempty, single line of text without outer spaces or control characters.")
        }
        return value
    }

    func waitSeconds(default seconds: Int) throws -> Int {
        guard let value = self["wait_seconds"] else { return seconds }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
            let i = value as? Int, (0...45).contains(i)
        else {
            throw Problem.invalid("wait_seconds must be an integer from 0 to 45.")
        }
        return i
    }
}

extension String {
    var isSafeLine: Bool {
        let banned = CharacterSet.controlCharacters.union(.newlines)
            .subtracting(CharacterSet(charactersIn: "\u{200D}"))
        return rangeOfCharacter(from: banned) == nil
    }

    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}
