import XCTest
@testable import LockInCore

private var utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

final class ScheduleTests: XCTestCase {
    let sleep = Schedule(weekdays: Set(1...7), startMinute: 23 * 60, endMinute: 7 * 60)

    func testMidnightCrossingWindow() {
        let w = sleep.window(containing: date("2026-12-08T02:00:00Z"), calendar: utc)
        XCTAssertEqual(w?.start, date("2026-12-07T23:00:00Z"))
        XCTAssertEqual(w?.end, date("2026-12-08T07:00:00Z"))
        XCTAssertNil(sleep.window(containing: date("2026-12-08T12:00:00Z"), calendar: utc))
        XCTAssertNil(sleep.window(containing: date("2026-12-08T07:00:00Z"), calendar: utc)) // end exclusive
    }

    func testWeekdayFilterUsesStartDay() {
        // 2026-12-07 is a Monday (weekday 2).
        let monNight = Schedule(weekdays: [2], startMinute: 23 * 60, endMinute: 60)
        XCTAssertNotNil(monNight.window(containing: date("2026-12-08T00:30:00Z"), calendar: utc)) // Tue 00:30, started Mon
        XCTAssertNil(monNight.window(containing: date("2026-12-09T00:30:00Z"), calendar: utc))    // Wed 00:30, started Tue
    }

    func testDueScheduleHandledOnce() {
        var lib = Library(profiles: [Profile(name: "Sleep", blocklist: Blocklist(name: "s", domains: []), defaultMinutes: 1,
                                             intensity: .focus, schedules: [sleep])])
        let due = lib.dueSchedule(at: date("2026-12-08T02:00:00Z"), calendar: utc)
        XCTAssertNotNil(due)
        lib.handledWindows.append(due!.key)
        XCTAssertNil(lib.dueSchedule(at: date("2026-12-08T03:00:00Z"), calendar: utc))
        XCTAssertNotNil(lib.dueSchedule(at: date("2026-12-08T23:30:00Z"), calendar: utc)) // next night
    }
}

final class ProfileTests: XCTestCase {
    func testAllowlistRemovesFromEnforcedBlocklist() {
        let p = Profile(name: "x", blocklist: Blocklist(name: "x", domains: ["youtube.com", "www.reddit.com"]),
                        allowedDomains: ["reddit.com"], defaultMinutes: 25, intensity: .soft)
        XCTAssertEqual(p.effectiveBlocklist.domains, ["youtube.com"])
    }
    func testDefaultsHaveFourIndependentProfiles() {
        let l = Library.defaults
        XCTAssertEqual(l.profiles.map(\.name), ["Studying", "Coding", "Deep Work", "Sleep"])
        XCTAssertEqual(Set(l.profiles.map(\.id)).count, 4)
        XCTAssertTrue(l.profiles.allSatisfy { $0.schedules.isEmpty })   // nothing auto-starts until the user opts in
        XCTAssertNil(l.dueSchedule(at: Date()))
    }
}

final class PomodoroTests: XCTestCase {
    func testPhases() {
        XCTAssertEqual(Pomodoro.total(work: 1500, rest: 300, cycles: 4), 6900)
        XCTAssertEqual(Pomodoro.phase(elapsed: 0, work: 1500, rest: 300, cycles: 4), .work(cycle: 1, remaining: 1500))
        XCTAssertEqual(Pomodoro.phase(elapsed: 1600, work: 1500, rest: 300, cycles: 4), .rest(cycle: 1, remaining: 200))
        XCTAssertEqual(Pomodoro.phase(elapsed: 1800, work: 1500, rest: 300, cycles: 4), .work(cycle: 2, remaining: 1500))
        XCTAssertEqual(Pomodoro.phase(elapsed: 6900, work: 1500, rest: 300, cycles: 4), .done)
    }
    func testWorkSecondsExcludeBreaks() {
        XCTAssertEqual(Pomodoro.workSeconds(elapsed: 1700, work: 1500, rest: 300, cycles: 4), 1500)
        XCTAssertEqual(Pomodoro.workSeconds(elapsed: 99999, work: 1500, rest: 300, cycles: 4), 6000)
    }
    func testEnginePomodoroSurvivesRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let clock = TestClock()
        let store = JSONStore<AppState>(url: dir.appendingPathComponent("s.json"))
        try SessionEngine(store: store, clock: clock)
            .start(objective: "p", kind: .pomodoro(work: 1500, rest: 300, cycles: 2), intensity: .focus, blocklist: Blocklist(name: "b", domains: []))
        clock.advance(1600)
        let e = try SessionEngine(store: store, clock: clock)
        XCTAssertEqual(e.pomodoroPhase(), .rest(cycle: 1, remaining: 200))
        XCTAssertEqual(e.remaining(), 1700)
    }
}

final class AnalyticsTests: XCTestCase {
    func session(_ start: String, minutes: Double, status: SessionStatus = .completed, profile: String? = nil,
                 objective: String = "t", attempts: [String: Int] = [:]) -> Session {
        let s = date(start)
        return Session(id: UUID(), objective: objective, kind: .countdown(seconds: minutes * 60), intensity: .soft,
                       blocklist: Blocklist(name: "b", domains: []), startedAt: s, endsAt: s.addingTimeInterval(minutes * 60),
                       highWater: s, status: status, endedAt: s.addingTimeInterval(minutes * 60), endRequestedAt: nil,
                       endReason: nil, blockedAttempts: 0, profileName: profile, attemptsByTarget: attempts)
    }

    func testTotalsCountsAndLongest() {
        let st = AppState(history: [session("2026-12-07T09:00:00Z", minutes: 50, profile: "Coding"),
                                    session("2026-12-07T14:00:00Z", minutes: 20, status: .abandoned, profile: "Studying"),
                                    session("2026-12-05T10:00:00Z", minutes: 90, profile: "Coding")])
        let a = Analytics(state: st, now: date("2026-12-07T20:00:00Z"), calendar: utc)
        XCTAssertEqual(a.today, 70 * 60)
        XCTAssertEqual(a.month, 160 * 60)
        XCTAssertEqual(a.completed, 2); XCTAssertEqual(a.abandoned, 1)
        XCTAssertEqual(a.longest, 90 * 60)
        XCTAssertEqual(a.byCategory().first?.0, "Coding")
        XCTAssertEqual(a.trend(days: 3).map { $0.1 / 60 }, [90, 0, 70])
    }

    func testStreak() {
        let st = AppState(history: [session("2026-12-05T10:00:00Z", minutes: 60), session("2026-12-06T10:00:00Z", minutes: 60),
                                    session("2026-12-04T10:00:00Z", minutes: 10)])
        // Today (12-07) has nothing yet: streak counts back from yesterday.
        XCTAssertEqual(Analytics(state: st, now: date("2026-12-07T08:00:00Z"), calendar: utc).streak(goalMinutes: 60), 2)
        XCTAssertEqual(Analytics(state: st, now: date("2026-12-08T08:00:00Z"), calendar: utc).streak(goalMinutes: 60), 0)
    }

    func testTopDistractions() {
        let st = AppState(history: [session("2026-12-07T09:00:00Z", minutes: 5, attempts: ["youtube.com": 3, "com.valvesoftware.steam": 1]),
                                    session("2026-12-07T10:00:00Z", minutes: 5, attempts: ["com.valvesoftware.steam": 4])])
        let top = Analytics(state: st, now: date("2026-12-07T20:00:00Z"), calendar: utc).topDistractions()
        XCTAssertEqual(top.map(\.0), ["com.valvesoftware.steam", "youtube.com"])
        XCTAssertEqual(top.first?.1, 5)
    }

    func testActiveSessionCountsUpToNow() {
        var s = session("2026-12-07T09:00:00Z", minutes: 60); s.status = .active; s.endedAt = nil
        let a = Analytics(state: AppState(current: s), now: date("2026-12-07T09:30:00Z"), calendar: utc)
        XCTAssertEqual(a.today, 30 * 60)
    }

    func testPreviousStateFormatStillDecodes() throws {
        let old = #"{"history":[{"id":"8C1B5C2A-6E2E-4B8E-9A1F-2A3B4C5D6E7F","objective":"x","kind":{"stopwatch":{}},"intensity":"soft","blocklist":{"name":"b","domains":[]},"startedAt":"2026-12-06T10:00:00Z","highWater":"2026-12-06T10:00:00Z","status":"completed","endedAt":"2026-12-06T11:00:00Z","blockedAttempts":2}]}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let st = try dec.decode(AppState.self, from: Data(old.utf8))
        XCTAssertNil(st.history[0].profileName)
    }
}
