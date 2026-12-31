import Foundation

/// Optional per-user LaunchAgent that relaunches Lock In at login and if it is killed (non-zero exit).
/// A normal quit (allowed when idle) exits 0 and is not relaunched. Removable any time from the app or by
/// deleting the plist — this is a documented, user-visible mechanism, not a hidden one.
enum LaunchGuard {
    static let label = "dev.lockin.guard"
    static var plistURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    static func install() throws {
        let exe = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
        let plist: [String: Any] = [
            "Label": label, "ProgramArguments": [exe], "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Interactive",
        ]
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: plistURL)
        launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
    }

    static func uninstall() {
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plistURL)
    }

    private static func launchctl(_ args: [String]) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = args
        try? p.run(); p.waitUntilExit()
    }
}
