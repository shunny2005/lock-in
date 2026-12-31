import Foundation

public struct RunningApp: Equatable, Sendable {
    public var bundleID: String
    public var pid: Int32
    public init(bundleID: String, pid: Int32) { self.bundleID = bundleID; self.pid = pid }
}

/// Decides which running apps must be asked to quit. Enforcement (NSWorkspace) lives in the app target;
/// this is the testable policy.
public enum AppPolicy {
    /// Never blockable, so the user can always recover, save work and reach System Settings.
    public static let essential: Set<String> = [
        "com.apple.finder", "com.apple.systempreferences", "com.apple.Terminal", "com.apple.dock",
        "com.apple.loginwindow", "com.apple.ActivityMonitor", "com.apple.SystemUIServer",
        "com.apple.controlcenter", "com.apple.Spotlight", "com.apple.security.Keychain-Access",
    ]

    /// Browsers that can run the Lock In extension. During a session they must have it live, or are asked to quit.
    public static let extensionBrowsers = ["com.google.Chrome", "com.google.Chrome.beta", "org.chromium.Chromium", "com.brave.Browser",
                                           "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi"]
    /// Browsers the extension can't control. They're closed during any session that blocks websites.
    public static let uncoveredBrowsers = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox",
                                           "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "org.torproject.torbrowser",
                                           "com.operasoftware.Opera", "com.kagi.kagimacOS", "app.zen-browser.zen",
                                           "com.duckduckgo.macos.browser", "com.openai.atlas"]

    public static func blocksWebsites(_ b: Blocklist) -> Bool { !b.domains.isEmpty || !b.paths.isEmpty || b.allowOnly }

    /// Everything to keep closed for a session. During a Pomodoro rest the profile's apps reopen,
    /// but uncovered browsers stay closed so websites remain blocked.
    public static func appsToClose(_ b: Blocklist, resting: Bool = false) -> [String] {
        (resting ? [] : b.apps) + (blocksWebsites(b) ? uncoveredBrowsers : [])
    }

    public static func isBlockable(_ bundleID: String, selfID: String?) -> Bool {
        !essential.contains(bundleID) && bundleID != selfID
    }

    public static func violations(running: [RunningApp], blocked: [String], selfID: String?) -> [RunningApp] {
        let set = Set(blocked.filter { isBlockable($0, selfID: selfID) })
        return running.filter { set.contains($0.bundleID) }
    }
}
