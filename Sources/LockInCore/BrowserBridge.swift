import Foundation

/// File-based contract between the app, the native messaging host and the browser extension.
/// The host only reads state.json; it never writes it, so it can't race the app's engine.
/// Attempts and heartbeats go to separate files the app owns ingesting.
public struct BrowserBridge {
    public let dir: URL
    public init(dir: URL) { self.dir = dir }

    public static var defaultDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LockIn")
    }

    var stateURL: URL { dir.appendingPathComponent("state.json") }
    var attemptsURL: URL { dir.appendingPathComponent("attempts.jsonl") }
    var heartbeatsDir: URL { dir.appendingPathComponent("heartbeats") }

    // MARK: Policy for the extension

    /// What the extension should enforce right now. `endsAt` lets it keep enforcing from cache if the host disappears.
    public static func policy(for state: AppState, now: Date) -> [String: Any] {
        guard let s = state.current else { return ["active": false] }
        let effectiveNow = max(now, s.highWater)
        if let end = s.endsAt, effectiveNow >= end { return ["active": false] }   // expired; app will reconcile
        var p: [String: Any] = [
            "active": true,
            "objective": s.objective,
            "intensity": s.intensity.rawValue,
            "profile": s.profileName ?? "",
            "startedAt": s.startedAt.timeIntervalSince1970 * 1000,
            "domains": s.blocklist.domains.compactMap(Hosts.normalize),
            "paths": s.blocklist.paths.compactMap(normalizePath),
            "allowOnly": s.blocklist.allowOnly,
            "allowed": s.blocklist.allowed.compactMap(Hosts.normalize),
        ]
        if let end = s.endsAt { p["endsAt"] = end.timeIntervalSince1970 * 1000 }
        return p
    }

    public func currentPolicy(now: Date = Date()) -> [String: Any] {
        let state = ((try? JSONStore<AppState>(url: stateURL).load()) ?? nil) ?? AppState()
        return Self.policy(for: state, now: now)
    }

    // MARK: Attempts (host appends, app drains)

    public func appendAttempt(target: String, at date: Date = Date()) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let line = try JSONSerialization.data(withJSONObject: ["target": target, "at": date.timeIntervalSince1970]) + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: attemptsURL) {
            defer { try? h.close() }
            try h.seekToEnd(); try h.write(contentsOf: line)
        } else {
            try line.write(to: attemptsURL)
        }
    }

    /// Atomically takes all pending attempts. Renaming first means a concurrent append lands in a fresh file, not lost.
    public func drainAttempts() -> [(target: String, at: Date)] {
        let taken = dir.appendingPathComponent("attempts.\(UUID().uuidString).draining")
        guard (try? FileManager.default.moveItem(at: attemptsURL, to: taken)) != nil else { return [] }
        defer { try? FileManager.default.removeItem(at: taken) }
        let text = (try? String(contentsOf: taken, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let t = o["target"] as? String, let at = o["at"] as? Double else { return nil }
            return (t, Date(timeIntervalSince1970: at))
        }
    }

    // MARK: Heartbeats (one file per browser bundle ID)

    public struct Heartbeat: Codable, Equatable {
        public var at: Date
        public var incognitoAllowed: Bool
        public var extensionVersion: String
        public init(at: Date, incognitoAllowed: Bool, extensionVersion: String) {
            self.at = at; self.incognitoAllowed = incognitoAllowed; self.extensionVersion = extensionVersion
        }
    }

    public func writeHeartbeat(browser: String, _ hb: Heartbeat) throws {
        try FileManager.default.createDirectory(at: heartbeatsDir, withIntermediateDirectories: true)
        try JSONStore<Heartbeat>(url: heartbeatsDir.appendingPathComponent(browser + ".json")).save(hb)
    }

    public func heartbeat(browser: String) -> Heartbeat? {
        ((try? JSONStore<Heartbeat>(url: heartbeatsDir.appendingPathComponent(browser + ".json")).load()) ?? nil)
    }

    /// The extension counts as enforcing if it checked in recently and may run in incognito windows
    /// (otherwise an incognito window is an unblocked browser).
    public static func isCompliant(_ hb: Heartbeat?, now: Date, maxAge: TimeInterval = 90) -> Bool {
        guard let hb else { return false }
        let age = now.timeIntervalSince(hb.at)
        return age >= -5 && age <= maxAge && hb.incognitoAllowed   // reject check-ins dated in the future (>5 s skew)
    }
}
