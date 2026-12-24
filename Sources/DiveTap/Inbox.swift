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

    private var canUpdate = false

    // Only the reader may replace the process. Never prefetch the next line
    // into libc while waiting for the main thread to finish a tool call.
    func read(update: InstalledUpdate? = nil) {
        let managed = update != nil && setvbuf(stdin, nil, _IONBF, 0) == 0
        while true {
            if managed, let update {
                var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&fd, 1, -1)
                if ready < 0 && errno == EINTR { continue }
                guard ready > 0 else { break }
                condition.lock()
                if canUpdate, frames.isEmpty, fd.revents == Int16(POLLIN) {
                    autoreleasepool { update.replaceIfNeeded() }
                }
                condition.unlock()
            }
            guard let line = readLine() else { break }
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

    func next(onIdle: (() -> Bool)? = nil) -> Frame? {
        var tick = onIdle
        condition.lock()
        defer { condition.unlock() }
        while frames.isEmpty && !eof {
            guard let poll = tick else {
                condition.wait()
                continue
            }
            if !condition.wait(until: Date(timeIntervalSinceNow: 0.15)), frames.isEmpty && !eof {
                condition.unlock()
                let watching = autoreleasepool(invoking: poll)
                condition.lock()
                if !watching {
                    tick = nil
                    canUpdate = true
                }
            }
        }
        return frames.first
    }

    var closed: Bool {
        condition.lock()
        defer { condition.unlock() }
        return eof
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

    func finish(canUpdate: Bool = false) {
        condition.lock()
        self.canUpdate = canUpdate
        frames.removeFirst()
        condition.broadcast()
        condition.unlock()
    }
}
