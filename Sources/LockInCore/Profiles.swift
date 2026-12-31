import Foundation

/// A recurring window, e.g. Sleep 23:00–07:00 on every day. Minutes are minutes after local midnight;
/// end <= start means the window crosses midnight. Weekdays use Calendar numbering (1 = Sunday).
public struct Schedule: Codable, Equatable, Sendable {
    public var weekdays: Set<Int>
    public var startMinute: Int
    public var endMinute: Int
    public init(weekdays: Set<Int>, startMinute: Int, endMinute: Int) {
        self.weekdays = weekdays; self.startMinute = startMinute; self.endMinute = endMinute
    }

    /// The window containing `date`, if any. A midnight-crossing window belongs to the weekday it starts on.
    public func window(containing date: Date, calendar: Calendar = .current) -> DateInterval? {
        let today = calendar.startOfDay(for: date)
        for dayOffset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let start = calendar.date(byAdding: .minute, value: startMinute, to: day) else { continue }
            let length = endMinute > startMinute ? endMinute - startMinute : endMinute + 1440 - startMinute
            guard let end = calendar.date(byAdding: .minute, value: length, to: start) else { continue }
            if date >= start && date < end { return DateInterval(start: start, end: end) }
        }
        return nil
    }
}

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var blocklist: Blocklist
    /// Domains never blocked even if a blocklist entry covers them (e.g. docs.google.com under google.com).
    public var allowedDomains: [String]
    public var defaultMinutes: Int
    public var intensity: Intensity
    public var schedules: [Schedule]

    public init(id: UUID = UUID(), name: String, blocklist: Blocklist, allowedDomains: [String] = [],
                defaultMinutes: Int, intensity: Intensity, schedules: [Schedule] = []) {
        self.id = id; self.name = name; self.blocklist = blocklist; self.allowedDomains = allowedDomains
        self.defaultMinutes = defaultMinutes; self.intensity = intensity; self.schedules = schedules
    }

    /// The blocklist actually enforced: allowlisted domains removed from the hosts list and carried
    /// along for the browser extension (which also uses them for allow-only mode).
    public var effectiveBlocklist: Blocklist {
        let allowed = Set(allowedDomains.compactMap(Hosts.normalize))
        var b = blocklist
        b.domains = blocklist.domains.compactMap(Hosts.normalize).filter { !allowed.contains($0) }
        b.paths = blocklist.paths.compactMap(normalizePath)
        b.allowed = allowed.sorted()
        return b
    }
}

public struct Library: Codable, Equatable {
    public var profiles: [Profile]
    public var dailyGoalMinutes: Int
    /// Keys "<profileID>@<windowStart>" for scheduled windows already started, so ending one early doesn't restart it.
    public var handledWindows: [String]
    public init(profiles: [Profile], dailyGoalMinutes: Int = 120, handledWindows: [String] = []) {
        self.profiles = profiles; self.dailyGoalMinutes = dailyGoalMinutes; self.handledWindows = handledWindows
    }

    public static let social = ["instagram.com", "tiktok.com", "x.com", "twitter.com", "facebook.com", "reddit.com", "snapchat.com", "threads.net"]
    public static let entertainment = ["youtube.com", "m.youtube.com", "youtu.be", "netflix.com", "twitch.tv", "hulu.com", "disneyplus.com", "primevideo.com",
                                       "old.reddit.com"]
    public static let games = ["store.steampowered.com", "steamcommunity.com", "epicgames.com", "roblox.com", "chess.com"]
    public static let feeds = ["youtube.com/shorts", "instagram.com/reels", "instagram.com/explore", "reddit.com/r/all",
                               "reddit.com/r/popular", "x.com/explore", "facebook.com/reel", "facebook.com/watch"]
    public static let gameApps = ["com.valvesoftware.steam", "com.epicgames.EpicGamesLauncher", "com.mojang.minecraftlauncher", "com.hnc.Discord"]

    public static var defaults: Library {
        Library(profiles: [
            Profile(name: "Studying", blocklist: Blocklist(name: "Studying", domains: social + entertainment + games,
                                                           apps: gameApps, paths: feeds),
                    allowedDomains: ["instructure.com", "docs.google.com", "chatgpt.com", "claude.ai"], defaultMinutes: 50, intensity: .focus),
            Profile(name: "Coding", blocklist: Blocklist(name: "Coding", domains: social + entertainment + games, apps: gameApps, paths: feeds),
                    allowedDomains: ["github.com", "stackoverflow.com", "developer.apple.com"], defaultMinutes: 90, intensity: .focus),
            // Allow-only in browsers with the extension; the hosts list still covers browsers without it.
            Profile(name: "Deep Work", blocklist: Blocklist(name: "Deep Work", domains: social + entertainment + games + ["news.ycombinator.com", "cnn.com", "nytimes.com", "amazon.com"],
                                                            apps: gameApps, paths: feeds, allowOnly: true),
                    allowedDomains: ["github.com", "githubusercontent.com", "stackoverflow.com", "developer.apple.com", "docs.google.com",
                                     "drive.google.com", "accounts.google.com", "claude.ai", "chatgpt.com", "wikipedia.org", "localhost"],
                    defaultMinutes: 90, intensity: .lockdown),
            Profile(name: "Sleep", blocklist: Blocklist(name: "Sleep", domains: social + entertainment + games, apps: gameApps),
                    defaultMinutes: 480, intensity: .focus),   // schedule is opt-in: set it in the profile editor
        ])
    }

    /// First profile whose schedule window contains `date` and hasn't been handled yet.
    public func dueSchedule(at date: Date, calendar: Calendar = .current) -> (Profile, DateInterval, key: String)? {
        for p in profiles {
            for s in p.schedules {
                if let w = s.window(containing: date, calendar: calendar) {
                    let key = "\(p.id)@\(Int(w.start.timeIntervalSince1970))"
                    if !handledWindows.contains(key) { return (p, w, key) }
                }
            }
        }
        return nil
    }
}
