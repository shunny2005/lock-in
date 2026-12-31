import XCTest
@testable import LockInCore

final class PathRuleTests: XCTestCase {
    func testNormalizePath() {
        XCTAssertEqual(normalizePath("https://www.YouTube.com/Shorts/"), "youtube.com/shorts")
        XCTAssertEqual(normalizePath("reddit.com/r/all?x=1"), "reddit.com/r/all")
        XCTAssertNil(normalizePath("youtube.com"))
        XCTAssertNil(normalizePath("youtube.com/"))
    }

    func testWeakeningRules() {
        let base = Blocklist(name: "b", domains: ["a.com"], paths: ["youtube.com/shorts"], allowOnly: true, allowed: ["github.com"])
        XCTAssertTrue(base.isWeakened(by: Blocklist(name: "b", domains: ["a.com"], paths: [], allowOnly: true, allowed: ["github.com"])))
        XCTAssertTrue(base.isWeakened(by: Blocklist(name: "b", domains: ["a.com"], paths: ["youtube.com/shorts"], allowOnly: false, allowed: ["github.com"])))
        XCTAssertTrue(base.isWeakened(by: Blocklist(name: "b", domains: ["a.com"], paths: ["youtube.com/shorts"], allowOnly: true, allowed: ["github.com", "x.com"])))
        XCTAssertFalse(base.isWeakened(by: Blocklist(name: "b", domains: ["a.com", "b.com"], paths: ["youtube.com/shorts", "x.com/explore"], allowOnly: true, allowed: [])))
    }

    func testDefaultProfilesBlockRequestedSitesAndGames() {
        for p in Library.defaults.profiles {
            let b = p.effectiveBlocklist
            for d in ["youtube.com", "instagram.com", "reddit.com"] {
                XCTAssertTrue(b.domains.contains(d), "\(p.name) \(d)")
            }
            for a in ["com.valvesoftware.steam", "com.mojang.minecraftlauncher", "com.hnc.Discord"] {
                XCTAssertTrue(b.apps.contains(a), "\(p.name) \(a)")
            }
        }
    }

    func testDeepWorkIsAllowOnly() {
        let b = Library.defaults.profiles[2].effectiveBlocklist
        XCTAssertTrue(b.allowOnly); XCTAssertTrue(b.allowed.contains("github.com"))
    }


}

final class BridgeTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func testPolicyReflectsActiveSessionAndExpiry() throws {
        let clock = TestClock()
        let e = try SessionEngine(store: JSONStore(url: dir.appendingPathComponent("state.json")), clock: clock)
        XCTAssertEqual(BrowserBridge.policy(for: e.state, now: clock.now)["active"] as? Bool, false)
        try e.start(objective: "o", kind: .countdown(seconds: 600), intensity: .focus,
                    blocklist: Library.defaults.profiles[0].effectiveBlocklist, profileName: "Studying")
        let p = BrowserBridge(dir: dir).currentPolicy(now: clock.now)   // read through the file, as the host does
        XCTAssertEqual(p["active"] as? Bool, true)
        XCTAssertEqual(p["profile"] as? String, "Studying")
        XCTAssertTrue((p["paths"] as! [String]).contains("youtube.com/shorts"))
        XCTAssertEqual(p["endsAt"] as? Double, clock.now.addingTimeInterval(600).timeIntervalSince1970 * 1000)
        XCTAssertEqual(BrowserBridge(dir: dir).currentPolicy(now: clock.now.addingTimeInterval(601))["active"] as? Bool, false)
    }

    func testAttemptsAppendAndDrainOnce() throws {
        let b = BrowserBridge(dir: dir)
        XCTAssertTrue(b.drainAttempts().isEmpty)
        try b.appendAttempt(target: "youtube.com/shorts"); try b.appendAttempt(target: "reddit.com")
        XCTAssertEqual(b.drainAttempts().map(\.target), ["youtube.com/shorts", "reddit.com"])
        XCTAssertTrue(b.drainAttempts().isEmpty)
        try b.appendAttempt(target: "x.com")
        XCTAssertEqual(b.drainAttempts().map(\.target), ["x.com"])
    }

    func testHeartbeatCompliance() throws {
        let b = BrowserBridge(dir: dir), now = Date()
        XCTAssertFalse(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now))
        try b.writeHeartbeat(browser: "com.google.Chrome", .init(at: now, incognitoAllowed: true, extensionVersion: "1"))
        XCTAssertTrue(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now.addingTimeInterval(60)))
        XCTAssertFalse(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now.addingTimeInterval(120)))
        try b.writeHeartbeat(browser: "com.google.Chrome", .init(at: now, incognitoAllowed: false, extensionVersion: "1"))
        XCTAssertFalse(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now))
    }

    func testHeartbeatFromTheFutureIsRejected() throws {
        let b = BrowserBridge(dir: dir), now = Date()
        try b.writeHeartbeat(browser: "com.google.Chrome", .init(at: now.addingTimeInterval(3600), incognitoAllowed: true, extensionVersion: "1"))
        XCTAssertFalse(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now))
    }

    func testHeartbeatWithSmallSkewIsAccepted() throws {
        let b = BrowserBridge(dir: dir), now = Date()
        try b.writeHeartbeat(browser: "com.google.Chrome", .init(at: now.addingTimeInterval(2), incognitoAllowed: true, extensionVersion: "1"))
        XCTAssertTrue(BrowserBridge.isCompliant(b.heartbeat(browser: "com.google.Chrome"), now: now))
    }
}
