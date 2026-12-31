import Foundation

public enum Intensity: String, Codable, CaseIterable, Sendable {
    case soft, focus, lockdown
}

public enum SessionKind: Codable, Equatable, Sendable {
    case countdown(seconds: TimeInterval)
    case stopwatch
    /// Work/rest cycles. Rest periods are scheduled breaks: app blocking pauses during them.
    case pomodoro(work: TimeInterval, rest: TimeInterval, cycles: Int)
}

public struct Blocklist: Codable, Equatable, Sendable {
    public var name: String
    public var domains: [String]
    /// Bundle identifiers of desktop apps blocked during the session.
    public var apps: [String]
    /// Sections of sites, "host/path-prefix" (e.g. "youtube.com/shorts"). Enforced by the browser extension only.
    public var paths: [String]
    /// Block every website except `allowed` (browser extension only; /etc/hosts can't express this).
    public var allowOnly: Bool
    /// Domains exempt from blocking; in allow-only mode, the only reachable sites.
    public var allowed: [String]

    public init(name: String, domains: [String], apps: [String] = [], paths: [String] = [],
                allowOnly: Bool = false, allowed: [String] = []) {
        self.name = name; self.domains = domains; self.apps = apps
        self.paths = paths; self.allowOnly = allowOnly; self.allowed = allowed
    }

    // Fields added after Phase 1 default to empty so older state files still decode.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        domains = try c.decode([String].self, forKey: .domains)
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        paths = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
        allowOnly = try c.decodeIfPresent(Bool.self, forKey: .allowOnly) ?? false
        allowed = try c.decodeIfPresent([String].self, forKey: .allowed) ?? []
    }

    /// True if `other` blocks less than this list in any dimension.
    public func isWeakened(by other: Blocklist) -> Bool {
        let n = { (xs: [String]) in Set(xs.compactMap(Hosts.normalize)) }
        let p = { (xs: [String]) in Set(xs.compactMap(normalizePath)) }
        if !n(domains).isSubset(of: n(other.domains)) { return true }
        if !Set(apps).isSubset(of: Set(other.apps)) { return true }
        if !p(paths).isSubset(of: p(other.paths)) { return true }
        if allowOnly && !other.allowOnly { return true }
        // Allowing more is weaker: in allow-only mode it opens sites; otherwise it exempts blocked ones.
        if !n(other.allowed).isSubset(of: n(allowed)) { return true }
        return false
    }
}

/// "https://www.YouTube.com/Shorts/" → "youtube.com/shorts". Nil if there's no path or the host is invalid.
public func normalizePath(_ raw: String) -> String? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
    guard let slash = s.firstIndex(of: "/"), let host = Hosts.normalize(String(s[..<slash])) else { return nil }
    var path = String(s[slash...]).split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? "/"
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    return path == "/" ? nil : host + path
}

public enum SessionStatus: String, Codable, Sendable { case active, completed, abandoned }

public struct Session: Codable, Equatable, Sendable {
    public var id: UUID
    public var objective: String
    public var kind: SessionKind
    public var intensity: Intensity
    public var blocklist: Blocklist
    public var startedAt: Date
    /// nil for stopwatch sessions.
    public var endsAt: Date?
    /// Highest wall-clock time ever observed; defends against the clock being set backwards.
    public var highWater: Date
    public var status: SessionStatus
    public var endedAt: Date?
    public var endRequestedAt: Date?
    public var endReason: String?
    public var blockedAttempts: Int
    // Optional so state files written before Phase 3 still decode.
    public var profileName: String?
    public var attemptsByTarget: [String: Int]?
}
