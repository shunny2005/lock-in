import Foundation

/// Domain cleanup shared by profiles and the browser policy.
public enum Hosts {
    public static func normalize(_ raw: String) -> String? {
        var d = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = d.range(of: "://") { d = String(d[r.upperBound...]) }
        d = String(d.split(separator: "/").first ?? "")
        d = String(d.split(separator: ":").first ?? "")
        if d.hasPrefix("*.") { d.removeFirst(2) }
        if d.hasPrefix("www.") { d.removeFirst(4) }
        guard d.contains("."), d.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return d
    }
}

/// Matches a URL host against a blocklist entry (exact or subdomain).
public func hostMatches(_ host: String, entry: String) -> Bool {
    guard let e = Hosts.normalize(entry) else { return false }
    var h = host.lowercased(); if h.hasPrefix("www.") { h.removeFirst(4) }
    return h == e || h.hasSuffix("." + e)
}
