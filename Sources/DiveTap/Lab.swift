import AppKit

/// Disposable local CI board. The random answer is absent from the task and
/// isn't displayed until the right button fires. The event counter is independent
/// of Skydive's text. Never capture the rest of the user's desktop.
final class Lab: NSObject {
    private let rows = ["Unit tests", "Layout snapshots", "Accessibility"]
    private let broken: Int
    private var backdrops: [NSWindow] = []
    private let code = String(Int.random(in: 100000...999999))
    private let window: NSWindow
    private let log = NSTextField(labelWithString: "")
    private var clicks: [Int] = []
    private var standalone = false

    private static let ink = NSColor(srgbRed: 0.09, green: 0.12, blue: 0.18, alpha: 1)
    private static let muted = NSColor(srgbRed: 0.32, green: 0.38, blue: 0.46, alpha: 1)
    private static let teal = NSColor(srgbRed: 0.01, green: 0.43, blue: 0.36, alpha: 1)
    private static let red = NSColor(srgbRed: 0.76, green: 0.19, blue: 0.14, alpha: 1)
    private static let paper = NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1)

    init(row: Int = Int.random(in: 0..<3)) {
        precondition((0..<3).contains(row))
        broken = row
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        if !NSApp.isRunning { NSApp.finishLaunching() }
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 668, height: 418),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = "DiveTap Lab"
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = Self.paper
        window.level = .floating
        window.center()
        let board = window.contentView!
        func label(
            _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
            _ color: NSColor, bold: Bool = false, mono: Bool = false
        ) {
            let field = NSTextField(labelWithString: text)
            field.textColor = color
            field.font =
                mono
                ? .monospacedSystemFont(ofSize: size, weight: .semibold)
                : .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            field.sizeToFit()
            field.setFrameOrigin(NSPoint(x: x, y: y))
            board.addSubview(field)
        }
        label("DIVETAP    /    LOCAL FIXTURE", 28, 374, 12, Self.teal, mono: true)
        label("Build checks", 28, 327, 29, Self.ink, bold: true)
        label("2 passed   ·   1 failed", 474, 334, 16, Self.muted)
        for (i, name) in rows.enumerated() {
            let y = CGFloat(242 - i * 75)
            let card = NSView(frame: NSRect(x: 26, y: y, width: 616, height: 66))
            card.wantsLayer = true
            card.layer?.cornerRadius = 13
            card.layer?.backgroundColor = NSColor.white.cgColor
            board.addSubview(card)
            label(name, 48, y + 22, 17, Self.ink, bold: true)
            label(
                i == broken ? "✕  Failed" : "✓  Passed", 325, y + 23, 16,
                i == broken ? Self.red : Self.teal, bold: true)
            let button = NSButton(title: "View log", target: self, action: #selector(reveal(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.frame = NSRect(x: 492, y: y + 13, width: 127, height: 38)
            button.tag = i
            button.setAccessibilityLabel("View log for \(name)")
            board.addSubview(button)
        }
        log.font = .monospacedSystemFont(ofSize: 19, weight: .semibold)
        log.textColor = Self.muted
        log.stringValue = "Select a check to inspect its log."
        log.frame = NSRect(x: 32, y: 29, width: 615, height: 31)
        board.addSubview(log)
    }

    @objc private func reveal(_ sender: NSButton) {
        clicks.append(sender.tag)
        if sender.tag == broken {
            log.textColor = Self.ink
            log.stringValue = "Failure code     \(code)"
        } else {
            log.textColor = Self.teal
            log.stringValue = "No errors in this check."
        }
        if standalone {
            emit(["clicks": clicks.count, "right_button": clicks == [broken], "code": code])
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.display()
        pump(0.20)
    }

    private func emit(_ item: Object) {
        FileHandle.standardOutput.write(Data((encode(item) + "\n").utf8))
    }

    /// An independent test target for the same run and result tools used in production.
    /// stdout is private to the test client. The challenge is never sent in the task.
    func serve(coverDesktop: Bool = false) {
        standalone = true
        if !coverDesktop { window.level = .normal }
        if coverDesktop {
            // Put a neutral canvas behind the paired test board. Other apps and
            // system UI can still appear over these ordinary, non-key windows.
            for screen in NSScreen.screens {
                let cover = NSWindow(
                    contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                cover.backgroundColor = NSColor(srgbRed: 0.85, green: 0.89, blue: 0.92, alpha: 1)
                cover.orderFrontRegardless()
                backdrops.append(cover)
            }
        }
        show()
        emit(["status": "ready", "expected_label": "Failure code     \(code)", "row": broken + 1])
        while window.isVisible { autoreleasepool { pump(0.1) } }
    }

    func run(_ runner: Runner) throws -> Object {
        let request = try Request([
            "task":
                "In the DiveTap Lab window only, click View log once for the Failed row. Return only the six digits of the failure code. Do not use any other window.",
            "mode": "act", "key": UUID().uuidString, "wait_seconds": 35,
        ])
        show()
        defer { window.close() }
        guard window.isVisible else { throw Problem("no_lab", "The test window could not open.") }
        var result = try runner.run(request)
        result["demo"] = "live"
        result["clicks"] = clicks.count
        result["right_button"] = clicks == [broken]
        if result["status"] as? String == "reported" {
            let ok = clicks == [broken] && result["answer"] as? String == code
            result["verified"] = ok
            result["status"] = ok ? "verified" : "unverified"
            result["check"] = "one_correct_click_and_exact_random_code"
        }
        return result
    }
}
