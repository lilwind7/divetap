import Foundation
import XCTest

@testable import DiveTap

final class ThreadTests: XCTestCase {
    let a = UUID().uuidString
    let b = UUID().uuidString
    let input: Object = ["task": "Read board", "key": "check-1", "wait_seconds": 0]
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fake = Fake()

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func server() throws -> MCPServer {
        let server = MCPServer(makeRunner: { [unowned self] _, _, _ in
            Runner(ledger: try Ledger(root: self.root), source: self.fake, desktop: self.fake)
        })
        let handshake = server.respond([
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2025-11-25"] as Object,
        ])
        XCTAssertNotNil(handshake?["result"])
        return server
    }

    func call(_ server: MCPServer, _ thread: String?, _ args: Object, result: Bool = false) throws -> Object {
        var params: Object = ["name": result ? "divetap_result" : "divetap_run", "arguments": args]
        if let thread { params["_meta"] = ["threadId": thread, "progressToken": UUID().uuidString] }
        let response = server.respond(["jsonrpc": "2.0", "method": "tools/call", "id": 7, "params": params])
        let tool = try XCTUnwrap(response?["result"] as? Object)
        return try XCTUnwrap(tool["structuredContent"] as? Object)
    }

    func testSharedServerAlternatesThreadsAndReopensLedger() throws {
        let first = try server()
        let sent = try call(first, a, input)
        let id = try XCTUnwrap(sent["id"] as? String)
        let byID: Object = ["id": id, "wait_seconds": 0]
        let byKey: Object = ["key": "check-1", "wait_seconds": 0]
        XCTAssertEqual(sent["status"] as? String, "pending")
        fake.mode = "done"
        let before = try Data(contentsOf: root.appendingPathComponent("receipts.json"))
        for other in [b, nil] {
            let denied = try call(first, other, byID, result: true)
            XCTAssertEqual(denied["code"] as? String, "unknown_id")
            XCTAssertNil(denied["answer"])
            XCTAssertNil(denied["id"])
            XCTAssertEqual(try call(first, other, byKey, result: true)["code"] as? String, "unknown_key")
            XCTAssertEqual(try call(first, other, input)["code"] as? String, "key_unavailable")
            let follow = try call(first, other, ["task": "Read next row", "browser_from": id])
            XCTAssertEqual(follow["code"] as? String, "browser_reference_unavailable")
            XCTAssertEqual(follow["sent"] as? Bool, false)
        }
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("receipts.json")), before)
        let resumed = try server()
        XCTAssertEqual(try call(resumed, a.lowercased(), byKey, result: true)["answer"] as? String, "a sample")
        XCTAssertEqual(try call(resumed, a, input)["reused"] as? Bool, true)
        XCTAssertEqual(try call(resumed, b, byID, result: true)["code"] as? String, "unknown_id")
        XCTAssertEqual(try call(resumed, a, byID, result: true)["id"] as? String, id)
        XCTAssertEqual(fake.count, 1)
        let wire = String(decoding: before, as: UTF8.self).lowercased()
        XCTAssertFalse(wire.contains(a.lowercased()))
        XCTAssertFalse(fake.text.lowercased().contains(a.lowercased()))
    }

    func testConnectionFallbackNeverInheritsLastThread() throws {
        let serverA = try server()
        fake.mode = "done"
        let id = try XCTUnwrap(try call(serverA, nil, input)["id"] as? String)
        let args: Object = ["id": id, "wait_seconds": 0]
        XCTAssertEqual(try call(serverA, a, args, result: true)["code"] as? String, "unknown_id")
        XCTAssertEqual(try call(serverA, nil, args, result: true)["id"] as? String, id)
        XCTAssertEqual(try call(server(), nil, args, result: true)["code"] as? String, "unknown_id")
        let identity = MCPIdentity()
        XCTAssertEqual(try identity.scope([:]), try identity.scope(["_meta": ["progressToken": 1]]))
        XCTAssertNotEqual(try identity.scope([:]), try MCPIdentity().scope([:]))
    }

    func testRejectsInvalidMetadataAndArgumentOverridesBeforeDispatch() throws {
        let server = try server()
        for invalid: Any in [
            NSNull(), true, 17, "", "not-a-uuid", a + "\u{0}", "00000000-0000-0000-0000-000000000000",
        ] {
            XCTAssertThrowsError(try MCPIdentity().scope(["_meta": ["threadId": invalid]]))
        }
        XCTAssertThrowsError(try MCPIdentity().scope(["_meta": false]))
        for key in ["threadId", "scope", "scopeHash", "_meta"] {
            var hostile = input
            hostile[key] = a
            XCTAssertEqual(try call(server, b, hostile)["code"] as? String, "invalid_arguments")
        }
        XCTAssertEqual(try call(server, "", input)["code"] as? String, "invalid_arguments")
        XCTAssertEqual(fake.count, 0)
    }

    func testExpiryAndLegacyNonceCannotBeClaimedByANewThread() throws {
        let time = Date().timeIntervalSince1970
        let params: Object = ["_meta": ["threadId": a]]
        let scope = try MCPIdentity().scope(params)
        let current = try Request(input, scope: scope)
        let prior = try Request(["task": "Read board", "key": "old"], scope: UUID().uuidString)
        let legacy = try Ticket(prior, source: fake, evidence: nil, time: time)
        let fresh = try Ticket(current, source: fake, evidence: nil, time: time)
        do {
            let ledger = try Ledger(root: root, now: time)
            try ledger.save(legacy)
            try ledger.save(fresh)
        }
        do {
            let ledger = try Ledger(root: root, now: time + 86399)
            XCTAssertThrowsError(try ledger.ticket(legacy.id, scope: current.scopeHash))
            XCTAssertThrowsError(try ledger.ticket(key: "old", scope: current.scopeHash))
            XCTAssertEqual(try ledger.ticket(fresh.id, scope: current.scopeHash).id, fresh.id)
        }
        let expired = try Ledger(root: root, now: time + 86400)
        XCTAssertThrowsError(try expired.ticket(fresh.id, scope: current.scopeHash))
        XCTAssertThrowsError(try expired.ticket(key: "check-1", scope: current.scopeHash))
    }
}
