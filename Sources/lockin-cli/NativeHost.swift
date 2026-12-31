import AppKit
import LockInCore

/// Chrome native messaging host: 4-byte little-endian length + UTF-8 JSON on stdin/stdout.
/// Chrome launches us with the caller's origin ("chrome-extension://<id>/") as the first argument.
/// stdout is the protocol channel, so nothing else may be printed.
enum NativeHost {
    static let name = "dev.lockin.host"
    static let extensionID = "lbcamdfholcbfgbichboahaklebfkblj"

    static func run() -> Never {
        let bridge = BrowserBridge(dir: BrowserBridge.defaultDir)
        let browser = callingBrowser() ?? "unknown"
        while let msg = read() {
            var reply: [String: Any] = ["ok": true]
            switch msg["type"] as? String {
            case "state":
                reply = bridge.currentPolicy()
                try? bridge.writeHeartbeat(browser: browser, .init(at: Date(),
                    incognitoAllowed: msg["incognitoAllowed"] as? Bool ?? false,
                    extensionVersion: msg["version"] as? String ?? "?"))
            case "attempt":
                if let t = msg["target"] as? String { try? bridge.appendAttempt(target: String(t.prefix(200))) }
            default:
                reply = ["ok": false, "error": "unknown message"]
            }
            reply["browser"] = browser
            write(reply)
        }
        exit(0)
    }

    static func read() -> [String: Any]? {
        let input = FileHandle.standardInput
        let header = input.readData(ofLength: 4)
        guard header.count == 4 else { return nil }
        let len = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard len > 0, len < 1_000_000 else { return nil }
        let body = input.readData(ofLength: len)
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }

    static func write(_ obj: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: obj) else { return }
        var len = UInt32(body.count).littleEndian
        FileHandle.standardOutput.write(Data(bytes: &len, count: 4) + body)
    }

    /// Bundle ID of the browser that launched us, walking up the process tree past helper processes.
    static func callingBrowser() -> String? {
        var pid = getppid()
        for _ in 0..<6 where pid > 1 {
            if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier { return id }
            pid = parent(of: pid)
        }
        return nil
    }

    static func parent(of pid: pid_t) -> pid_t {
        var info = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Installation

    /// Chromium-family browsers on macOS that read per-user native messaging manifests.
    static let manifestDirs = [
        "Google/Chrome", "Google/Chrome Beta", "Chromium", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Arc/User Data", "Vivaldi",
    ].map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/\($0)/NativeMessagingHosts") }

    static func install(executable: String) throws -> [String] {
        let manifest: [String: Any] = [
            "name": name, "description": "Lock In session bridge", "path": executable, "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        var written: [String] = []
        for dir in manifestDirs where FileManager.default.fileExists(atPath: dir.deletingLastPathComponent().path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("\(name).json")
            try data.write(to: url); written.append(url.path)
        }
        return written
    }

    static func uninstall() -> [String] {
        manifestDirs.map { $0.appendingPathComponent("\(name).json") }
            .filter { (try? FileManager.default.removeItem(at: $0)) != nil }.map(\.path)
    }
}
