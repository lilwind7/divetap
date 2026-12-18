import Foundation
import XCTest

@testable import DiveTap

final class RequestTests: XCTestCase {
    func testRejectsUnsupportedInputBeforeDispatch() {
        for bad in [
            [:], ["task": ""], ["task": "a\nb"], ["task": "a\u{0000}b"], ["task": "a\u{202E}b"],
            ["task": "x", "context": "secret\rtext"], ["task": NSNull()], ["task": "x", "arg": 2],
            ["task": "x", "fields": ["foo", "foo"]], ["task": "x", "fields": []],
            ["task": "x", "fields": ["illegal key"]], ["task": "x", "wait_seconds": true],
            ["task": "x", "wait_seconds": 0.5], ["task": "x", "wait_seconds": 46],
            ["task": "x", "mode": "arbitrary"], ["task": "x", "check_app": "com.apple.example"],
            ["task": "x", "key": "../secret"], ["task": String(repeating: "🍎", count: 351)],
        ] as [Object] {
            XCTAssertThrowsError(try Request(bad))
        }
    }

    func testValidInputAndHiddenExpectation() throws {
        let input = try Request([
            "task": "Observe 🧑‍💻", "mode": "act", "check_app": "org.local.fixture",
            "check_text": "hidden", "context": "预览", "fields": ["label"],
        ])
        let prompt = input.prompt(marker: "ABCD")
        XCTAssertTrue(prompt.contains("预览"))
        XCTAssertTrue(prompt.contains("ABCD"))
        XCTAssertFalse(prompt.contains("hidden"))
        XCTAssertFalse(prompt.contains("org.local.fixture"))
    }

    func testBadTitlesNeverBecomeSuccess() {
        for title in [
            "", "OK", " Z", "OK Z", "OK  Z", "OK <answer> Z", "OK abc X", "OK Z space Z",
            "OK 1\n2 Z", "OK value… Z", "OK abc Z suffix", "MAYBE value Z",
            "OK a\u{001B} Z", "OK \(String(repeating: "A", count: 32768)) Z",
        ] {
            XCTAssertNil(Reply(title: title, marker: "Z", fields: []))
        }
    }

    func testStructuredReplyRejectsExtraMissingAndDuplicateKeys() {
        let valid = #"OK {"a":"xx:yy","b":"引号\""} MARK"#
        let fields = ["a", "b"]
        XCTAssertEqual(Reply(title: valid, marker: "MARK", fields: fields)?.values?["a"], "xx:yy")
        for body in [
            #"{"a":"x"}"#, #"{"a":1,"b":"v"}"#, #"{"a":"x","b":"z","c":"t"}"#,
            #"{"a":"x","b":"t","b":"t"}"#, #"{"a":"x","b":"y","\u0062":"z"}"#,
            #"{"a":"\u0000","b":"y"}"#, "not JSON",
        ] {
            XCTAssertNil(Reply(title: "OK \(body) MARK", marker: "MARK", fields: fields))
        }
        XCTAssertEqual(Reply(title: "ASK Which one? MARK", marker: "MARK", fields: fields)?.status, "needs_input")
    }

    func testCLIValidatesOptions() throws {
        let tokens = ["--key", "test-1", "--act", "--fields", "one,two", "--wait", "0", "--", "--task"]
        let request = try Request(CLI.arguments(tokens))
        XCTAssertEqual(request.task, "--task")
        XCTAssertEqual(request.fields, ["one", "two"])
        XCTAssertEqual(request.wait, 0)
        XCTAssertThrowsError(try CLI.arguments(["--wait", "1", "--wait", "2"]))
        XCTAssertThrowsError(try CLI.arguments(["--not-a-flag"]))
        XCTAssertThrowsError(try CLI.arguments(["one", "two"]))
    }
}
