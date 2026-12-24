import CryptoKit
import Darwin
import Foundation

/// A standalone stdio host may never see the shared app server's config refresh.
/// Only follow the installer's fixed path. No paths or state come from RPC input.
final class InstalledUpdate {
    let path: String
    private let original: String
    private var inode: ino_t

    init?(path: String = CommandLine.arguments[0]) {
        // Codex may filter CODEX_HOME out of the server's environment.
        // Follow only the exact absolute path used to launch this installation.
        guard path.hasPrefix("/"), path.hasSuffix("/skills/divetap/scripts/divetap"),
            !path.split(separator: "/").contains(".."),
            let id = Self.owned(path), let bytes = try? Data(contentsOf: URL(fileURLWithPath: path))
        else { return nil }
        self.path = path
        inode = id
        original = Self.hash(bytes)
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func owned(_ path: String) -> ino_t? {
        var s = stat()
        guard lstat(path, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFREG,
            s.st_mode & 0o022 == 0
        else { return nil }
        return s.st_ino
    }

    func replaceIfNeeded() {
        guard let id = Self.owned(path), id != inode else { return }
        let url = URL(fileURLWithPath: path)
        let flag = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
            ".divetap-stdio-v1")
        guard Self.owned(flag.path) != nil, let marker = try? String(contentsOf: flag, encoding: .utf8),
            let data = try? Data(contentsOf: url), Self.owned(path) == id
        else { return }
        let revision = Self.hash(data)
        guard marker == revision + "\n" else { return }
        inode = id
        guard revision != original else { return }
        // Preserve the two pipes and PID. This happens before reading any byte
        // of the next frame. Failure leaves the old process ready to read it.
        let args = [path, "mcp", "--resume-stdio-v1"].map { value in value.withCString { strdup($0) } } + [nil]
        defer { for arg in args { free(arg) } }
        guard args.dropLast().allSatisfy({ $0 != nil }) else { return }
        _ = execv(path, args)
    }
}
