import Foundation

/// Read cancellations while the main thread is polling. Never send a global
/// stop to Skydive, which may by then be working for another session.
final class Inbox {
    final class Frame {
        let message: Object?
        var cancelled = false
        init(_ object: Object?) { message = object }
    }

    private let condition = NSCondition()
    private var frames: [Frame] = []
    private var eof = false

    func read() {
        while let line = readLine() {
            autoreleasepool {
                let data = Data(line.utf8)
                let object =
                    data.count <= 1_048_576 ? (try? JSONSerialization.jsonObject(with: data)) as? Object : nil
                enqueue(object)
            }
        }
        condition.lock()
        eof = true
        condition.broadcast()
        condition.unlock()
    }

    func enqueue(_ message: Object?) {
        condition.lock()
        defer { condition.unlock() }
        if message?["jsonrpc"] as? String == "2.0",
            message?["method"] as? String == "notifications/cancelled", message?["id"] == nil,
            let id = MCPServer.RequestID((message?["params"] as? Object)?["requestId"])
        {
            for frame in frames where MCPServer.RequestID(frame.message?["id"]) == id {
                frame.cancelled = true
            }
            return
        }
        while frames.count >= 32 { condition.wait() }
        frames.append(Frame(message))
        condition.broadcast()
    }

    func next() -> Frame? {
        condition.lock()
        defer { condition.unlock() }
        while frames.isEmpty && !eof { condition.wait() }
        return frames.first
    }

    func cancelled(_ frame: Frame) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return frame.cancelled
    }

    func stopped(_ frame: Frame) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return eof || frame.cancelled
    }

    func finish() {
        condition.lock()
        frames.removeFirst()
        condition.broadcast()
        condition.unlock()
    }
}
