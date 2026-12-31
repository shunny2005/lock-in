import XCTest
@testable import LockInCore

final class TestClock: Clock, @unchecked Sendable {
    var t: Date
    init(_ t: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.t = t }
    var now: Date { t }
    func advance(_ s: TimeInterval) { t = t.addingTimeInterval(s) }
}

final class EngineTests: XCTestCase {
    var dir: URL!; var clock: TestClock!
    let bl = Blocklist(name: "t", domains: ["youtube.com", "reddit.com"])

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        clock = TestClock()
    }
    func engine() throws -> SessionEngine { try SessionEngine(store: JSONStore(url: dir.appendingPathComponent("s.json")), clock: clock) }

    func testCountdownCompletesAndRecordsHistory() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1500), intensity: .soft, blocklist: bl)
        XCTAssertEqual(e.remaining(), 1500)
        clock.advance(1499); XCTAssertFalse(e.reconcile())
        clock.advance(2); XCTAssertTrue(e.reconcile())
        XCTAssertNil(e.current); XCTAssertEqual(e.state.history.first?.status, .completed)
    }

    func testSurvivesRestartAndSleep() throws {
        var e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 3000), intensity: .lockdown, blocklist: bl)
        clock.advance(1000)            // app closed / machine asleep
        e = try engine()               // relaunch
        XCTAssertEqual(e.remaining(), 2000)
        clock.advance(2001); e = try engine()
        XCTAssertNil(e.current); XCTAssertEqual(e.state.history.count, 1)
    }

    func testClockRollbackCannotExtendOrShorten() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1000), intensity: .lockdown, blocklist: bl)
        clock.advance(600); e.reconcile()
        clock.advance(-500)            // user sets clock back
        XCTAssertEqual(e.remaining(), 400)      // does not grow back
        let e2 = try engine(); XCTAssertEqual(e2.remaining(), 400)
    }

    func testSoftEndsImmediately() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1000), intensity: .soft, blocklist: bl)
        try e.end()
        XCTAssertEqual(e.state.history.first?.status, .abandoned)
    }

    func testFocusNeedsTwoStepsButNoWait() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1000), intensity: .focus, blocklist: bl)
        XCTAssertThrowsError(try e.end()) // not confirmed yet
        try e.requestEnd(); try e.cancelEndRequest()
        XCTAssertThrowsError(try e.end()) // backing out resets it
        try e.requestEnd(); try e.end()
        XCTAssertNil(e.current)
    }

    func testLockdownCannotEnd() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1000), intensity: .lockdown, blocklist: bl)
        XCTAssertThrowsError(try e.end())
        XCTAssertThrowsError(try e.requestEnd())
        XCTAssertNotNil(e.current)
    }

    func testBlocklistCannotBeWeakenedOutsideSoft() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .countdown(seconds: 1000), intensity: .focus, blocklist: bl)
        XCTAssertThrowsError(try e.updateBlocklist(Blocklist(name: "t", domains: ["youtube.com"])))
        XCTAssertNoThrow(try e.updateBlocklist(Blocklist(name: "t", domains: ["youtube.com", "reddit.com", "x.com"])))
    }

    func testOnlyOneActiveSession() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .stopwatch, intensity: .soft, blocklist: bl)
        XCTAssertThrowsError(try e.start(objective: "y", kind: .stopwatch, intensity: .soft, blocklist: bl))
    }

    func testStopwatchStopIsCompleted() throws {
        let e = try engine()
        try e.start(objective: "x", kind: .stopwatch, intensity: .soft, blocklist: bl)
        clock.advance(120); XCTAssertEqual(e.elapsed(), 120)
        try e.end()
        XCTAssertEqual(e.state.history.first?.status, .completed)
    }
}

final class HostsTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(Hosts.normalize("https://www.YouTube.com/shorts"), "youtube.com")
        XCTAssertEqual(Hosts.normalize("*.reddit.com"), "reddit.com")
        XCTAssertNil(Hosts.normalize("nodots"))
        XCTAssertNil(Hosts.normalize("bad host.com"))
    }
    func testHostMatches() {
        XCTAssertTrue(hostMatches("m.youtube.com", entry: "youtube.com"))
        XCTAssertTrue(hostMatches("www.youtube.com", entry: "youtube.com"))
        XCTAssertFalse(hostMatches("notyoutube.com", entry: "youtube.com"))
    }
}

final class AppPolicyTests: XCTestCase {
    func testUncoveredBrowsersAreClosedOnlyWhenWebsitesAreBlocked() {
        let web = Blocklist(name: "w", domains: ["a.com"], apps: ["game"])
        XCTAssertTrue(AppPolicy.appsToClose(web).contains("com.apple.Safari"))
        XCTAssertTrue(AppPolicy.appsToClose(web).contains("game"))
        XCTAssertFalse(AppPolicy.appsToClose(web, resting: true).contains("game"))
        XCTAssertTrue(AppPolicy.appsToClose(web, resting: true).contains("org.mozilla.firefox"))
        XCTAssertEqual(AppPolicy.appsToClose(Blocklist(name: "a", domains: [], apps: ["game"])), ["game"])
    }
    let running = [RunningApp(bundleID: "com.valvesoftware.steam", pid: 1), RunningApp(bundleID: "com.hnc.Discord", pid: 2),
                   RunningApp(bundleID: "com.apple.finder", pid: 3), RunningApp(bundleID: "dev.lockin", pid: 4)]

    func testOnlyBlockedAppsAreViolations() {
        let v = AppPolicy.violations(running: running, blocked: ["com.valvesoftware.steam"], selfID: "dev.lockin")
        XCTAssertEqual(v.map(\.pid), [1])
    }
    func testEssentialAndSelfNeverBlocked() {
        let v = AppPolicy.violations(running: running, blocked: ["com.apple.finder", "dev.lockin"], selfID: "dev.lockin")
        XCTAssertTrue(v.isEmpty)
    }
    func testOldStateWithoutAppsDecodes() throws {
        let json = #"{"name":"x","domains":["a.com"]}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(Blocklist.self, from: json).apps, [])
    }
    func testRemovingAppIsWeakening() {
        let a = Blocklist(name: "x", domains: ["a.com"], apps: ["com.valvesoftware.steam"])
        XCTAssertTrue(a.isWeakened(by: Blocklist(name: "x", domains: ["a.com"])))
        XCTAssertFalse(a.isWeakened(by: Blocklist(name: "x", domains: ["www.a.com"], apps: ["com.valvesoftware.steam", "y"])))
    }
}
