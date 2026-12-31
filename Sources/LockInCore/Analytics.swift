import Foundation

extension Session {
    /// Focused seconds up to `now` (or end). Pomodoro breaks don't count.
    public func focusedSeconds(now: Date) -> TimeInterval {
        let end = endedAt ?? min(now, endsAt ?? now)
        let elapsed = max(0, end.timeIntervalSince(startedAt))
        if case .pomodoro(let w, let r, let c) = kind { return Pomodoro.workSeconds(elapsed: elapsed, work: w, rest: r, cycles: c) }
        return elapsed
    }
}

/// Pure aggregation over local history. Sessions are attributed to the day they started.
public struct Analytics {
    public let sessions: [Session]
    public let now: Date
    public let calendar: Calendar

    public init(state: AppState, now: Date, calendar: Calendar = .current) {
        sessions = state.history + (state.current.map { [$0] } ?? [])
        self.now = now; self.calendar = calendar
    }

    public func focused(in interval: DateInterval) -> TimeInterval {
        sessions.filter { interval.contains($0.startedAt) }.reduce(0) { $0 + $1.focusedSeconds(now: now) }
    }

    public func focused(on day: Date) -> TimeInterval {
        let s = calendar.startOfDay(for: day)
        return focused(in: DateInterval(start: s, end: calendar.date(byAdding: .day, value: 1, to: s)!))
    }

    public var today: TimeInterval { focused(on: now) }
    public var week: TimeInterval { calendar.dateInterval(of: .weekOfYear, for: now).map(focused(in:)) ?? 0 }
    public var month: TimeInterval { calendar.dateInterval(of: .month, for: now).map(focused(in:)) ?? 0 }

    public var completed: Int { sessions.filter { $0.status == .completed }.count }
    public var abandoned: Int { sessions.filter { $0.status == .abandoned }.count }
    public var longest: TimeInterval { sessions.map { $0.focusedSeconds(now: now) }.max() ?? 0 }

    public func topDistractions(limit: Int = 5) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for s in sessions { for (k, v) in s.attemptsByTarget ?? [:] { counts[k, default: 0] += v } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map { ($0.key, $0.value) }
    }

    /// Focus time grouped by profile (category) or objective (task).
    public func byCategory() -> [(String, TimeInterval)] { group { $0.profileName ?? "No profile" } }
    public func byTask() -> [(String, TimeInterval)] { group { $0.objective } }

    private func group(_ key: (Session) -> String) -> [(String, TimeInterval)] {
        var m: [String: TimeInterval] = [:]
        for s in sessions { m[key(s), default: 0] += s.focusedSeconds(now: now) }
        return m.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    /// Daily totals, oldest first.
    public func trend(days: Int) -> [(Date, TimeInterval)] {
        (0..<days).reversed().map { off in
            let d = calendar.date(byAdding: .day, value: -off, to: calendar.startOfDay(for: now))!
            return (d, focused(on: d))
        }
    }

    /// Consecutive days meeting the goal, ending today (today counts only once met; an unmet today doesn't break the streak).
    public func streak(goalMinutes: Int) -> Int {
        let goal = TimeInterval(goalMinutes * 60)
        var day = calendar.startOfDay(for: now), n = 0
        if focused(on: day) < goal { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while focused(on: day) >= goal { n += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        return n
    }
}
