import Foundation

/// Atomic JSON persistence in a single file. Writes go through a temp file + rename.
public struct JSONStore<T: Codable> {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try dec.decode(T.self, from: data)
    }

    public func save(_ value: T) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(value).write(to: url, options: .atomic)
    }
}

public struct AppState: Codable, Equatable {
    public var current: Session?
    public var history: [Session] = []
    public init(current: Session? = nil, history: [Session] = []) { self.current = current; self.history = history }
}
