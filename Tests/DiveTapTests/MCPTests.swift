import Foundation
import XCTest

@testable import DiveTap

final class MCPTests: XCTestCase {
    let server = MCPServer()

    func rpc(_ method: String, _ params: Object = [:]) -> Object? {
        server.respond(["jsonrpc": "2.0", "id": "t1", "method": method, "params": params])
    }

    func connect() {
        let response = rpc("initialize", ["protocolVersion": "2025-06-18"])
        XCTAssertEqual((response?["result"] as? Object)?["protocolVersion"] as? String, "2025-06-18")
    }

    func testHandshakeAndOfflineDemo() throws {
        XCTAssertNotNil(rpc("tools/list")?["error"])
        connect()
        let tools = try XCTUnwrap((rpc("tools/list")?["result"] as? Object)?["tools"] as? [Object])
        XCTAssertEqual(
            Set(tools.compactMap { $0["name"] as? String }),
            ["divetap_run", "divetap_result", "divetap_doctor", "divetap_demo"])
        let output = try XCTUnwrap(rpc("tools/call", ["name": "divetap_demo"])?["result"] as? Object)
        let value = try XCTUnwrap(output["structuredContent"] as? Object)
        let text = try XCTUnwrap((output["content"] as? [Object])?.first?["text"] as? String)
        XCTAssertEqual(text, encode(value))
        XCTAssertEqual(value["status"] as? String, "simulated")
        XCTAssertEqual(value["simulated_submissions"] as? Int, 1)
        XCTAssertEqual(value["desktop_used"] as? Bool, false)
        XCTAssertEqual(value["verified"] as? Bool, false)
    }

    func testMalformedAndUnknownMessages() {
        XCTAssertNotNil(server.respond(nil)?["error"])
        XCTAssertNotNil(server.respond(["method": "tools/list"])?["error"])
        XCTAssertNotNil(server.respond(["jsonrpc": "2.0", "id": true, "method": "initialize"])?["error"])
        connect()
        XCTAssertNotNil(rpc("tools/call", ["name": "nonexistent"])?["error"])
        XCTAssertNotNil(rpc("unknown")?["error"])
        XCTAssertNil(
            server.respond(["jsonrpc": "2.0", "method": "tools/call", "params": ["name": "divetap_demo"]]))
        XCTAssertNil(server.respond(["jsonrpc": "2.0", "method": "notifications/initialized"]))
    }

    func testVagueStepFailsAtTheToolBoundaryBeforeLaunch() throws {
        connect()
        let params: Object = [
            "name": "divetap_run",
            "arguments": ["task": "再查一下刚才那笔。", "launch": true, "focus_app": BrowserIntent.chrome],
        ]
        let message: Object = ["jsonrpc": "2.0", "id": "t", "method": "tools/call", "params": params]
        let response = try XCTUnwrap(server.respond(message, cancelled: { true })?["result"] as? Object)
        let body = try XCTUnwrap(response["structuredContent"] as? Object)
        XCTAssertEqual(response["isError"] as? Bool, true)
        XCTAssertEqual(body["code"] as? String, "missing_context")
        XCTAssertNil(body["id"])
    }

    func testMalformedLiveRequestsFailClosed() {
        connect()
        for args in [["live": 1], ["live": "true"], ["live": NSNull()], ["fake": true]] as [Object] {
            let result = rpc("tools/call", ["name": "divetap_demo", "arguments": args])?["result"] as? Object
            XCTAssertEqual(result?["isError"] as? Bool, true)
        }
        let failure = rpc("tools/call", ["name": "divetap_run", "arguments": ["task": "invalid\ninput"]])
        XCTAssertEqual((failure?["result"] as? Object)?["isError"] as? Bool, true)
    }

    func testLaunchIsOptionalAndOnlyExposedOnRun() throws {
        connect()
        let catalog = try XCTUnwrap((rpc("tools/list")?["result"] as? Object)?["tools"] as? [Object])
        for tool in catalog {
            let schema = try XCTUnwrap(tool["inputSchema"] as? Object)
            let props = try XCTUnwrap(schema["properties"] as? Object)
            if tool["name"] as? String == "divetap_run" {
                let flag = try XCTUnwrap(props["launch"] as? Object)
                XCTAssertEqual(flag["default"] as? Bool, false)
                XCTAssertEqual(flag["type"] as? String, "boolean")
                XCTAssertEqual((props["return_to_codex"] as? Object)?["type"] as? String, "boolean")
                XCTAssertEqual((props["focus_app"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["reuse_browser"] as? Object)?["type"] as? String, "boolean")
                XCTAssertEqual((props["browser_url"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_title"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_destination_origin"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_confirm_origin"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_resource_type"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_resource_id"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_title_contains"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_confirm_url"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["browser_from"] as? Object)?["type"] as? String, "string")
                XCTAssertEqual((props["expect_answer"] as? Object)?["type"] as? String, "string")
            } else {
                XCTAssertNil(props["launch"])
                XCTAssertNil(props["return_to_codex"])
                XCTAssertNil(props["focus_app"])
                XCTAssertNil(props["reuse_browser"])
                XCTAssertNil(props["browser_url"])
                XCTAssertNil(props["browser_title"])
                XCTAssertNil(props["browser_from"])
                XCTAssertNil(props["browser_destination_origin"])
                XCTAssertNil(props["browser_confirm_url"])
                XCTAssertNil(props["browser_confirm_origin"])
                XCTAssertNil(props["browser_title_contains"])
                XCTAssertNil(props["browser_resource_type"])
                XCTAssertNil(props["browser_resource_id"])
                XCTAssertNil(props["expect_answer"])
            }
        }
        XCTAssertThrowsError(
            try Tools.call("divetap_run", ["task": "Read", "launch": true], cancelled: { true }, scope: "test")
        ) {
            XCTAssertEqual(($0 as? Problem)?.code, "cancelled")
        }
    }

    func testCancellationAppliesToRequestedFrameOnly() throws {
        let inbox = Inbox()
        inbox.enqueue(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        inbox.enqueue(["jsonrpc": "2.0", "id": "1", "method": "ping"])
        inbox.enqueue(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 1]])
        XCTAssertTrue(inbox.stopped(try XCTUnwrap(inbox.next())))
        inbox.finish()
        XCTAssertFalse(inbox.stopped(try XCTUnwrap(inbox.next())))
    }

    func testIdleWorkDoesNotHoldTheInboxLockOrDelayQueuedFrames() throws {
        let inbox = Inbox()
        let frame = try XCTUnwrap(
            inbox.next {
                XCTAssertFalse(inbox.closed)
                inbox.enqueue(["id": 1])
                return false
            })
        XCTAssertEqual(frame.message?["id"] as? Int, 1)
        XCTAssertTrue(
            inbox.next {
                XCTFail("A request was already queued")
                return false
            } === frame)
        inbox.finish()
    }
}
