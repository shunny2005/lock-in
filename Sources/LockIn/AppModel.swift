import SwiftUI
import LockInCore

@MainActor
final class AppModel: ObservableObject {
    let engine: SessionEngine
    private let libraryStore: JSONStore<Library>
    @Published var library: Library
    @Published var tick = 0
    @Published var enforcementError: String?
    @Published var appsEnforced = false
    @Published var guardInstalled = LaunchGuard.isInstalled
    let installedApps = AppEnforcer.installedApps()
    private let apps = AppEnforcer()
    let bridge = BrowserBridge(dir: BrowserBridge.defaultDir)
    private var timer: Timer?
    private var cadence = 0

    var canQuit: Bool { engine.current.map { $0.intensity == .soft } ?? true }

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LockIn")
        engine = try! SessionEngine(store: JSONStore(url: dir.appendingPathComponent("state.json")))
        libraryStore = JSONStore(url: dir.appendingPathComponent("library.json"))
        library = (try? libraryStore.load()) ?? Library.defaults
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.onTick() }
        }
        apps.onAttempt = { [weak self] id in try? self?.engine.recordBlockedAttempt(target: id); self?.tick += 1 }
        // Resume enforcement after a relaunch/reboot if a session is still running.
        if let s = engine.current { enforce(s.blocklist) }
    }

    func onTick() {
        if engine.reconcile() { release(); tick += 1 }
        if engine.current == nil { startDueSchedule() }
        syncBreakState()
        if cadence % 4 == 0 { syncBrowsers() }
        cadence += 1
        // Redraw only when something visible can change: the countdown (1 s) while a session runs, else every 4 s.
        // While idle, redraw only when what the window shows has changed (checked every 2 s): each redraw
        // leaks SwiftUI Observation registrations (365k after 3 days, 2026-12-29 heap), so idle redraws are avoided.
        if engine.current != nil {
            if cadence % 2 == 0 { tick += 1 }
        } else if cadence % 4 == 0 {
            let sig = idleSignature()
            if sig != lastIdleSignature { lastIdleSignature = sig; tick += 1 }
        }
    }

    private var lastIdleSignature = ""
    /// Everything the idle window displays that can change without a user action or session event.
    private func idleSignature() -> String {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        let browsers = installedBrowsers.map { "\($0.id)=\(extensionStatus($0.id))" }.joined(separator: ",")
        return "\(minute)|\(browsers)|\(appsEnforced)|\(guardInstalled)"
    }

    // MARK: Sessions

    func start(objective: String, kind: SessionKind, profile: Profile, endsAt: Date? = nil) {
        do {
            let s = try engine.start(objective: objective, kind: kind, intensity: profile.intensity,
                                     blocklist: profile.effectiveBlocklist, profileName: profile.name, endsAt: endsAt)
            enforce(s.blocklist)
        } catch { enforcementError = "\(error)" }
        tick += 1
    }

    func end() {
        do { try engine.end(); release() } catch { enforcementError = "\(error)" }
        tick += 1
    }

    /// Scheduled profiles (e.g. Sleep) start themselves and end at the window's end. Each window starts once,
    /// so ending a Soft/Focus scheduled session early doesn't immediately restart it.
    private func startDueSchedule() {
        guard let (profile, window, key) = library.dueSchedule(at: Date()) else { return }
        library.handledWindows.append(key)
        library.handledWindows = Array(library.handledWindows.suffix(200))
        saveLibrary()
        start(objective: profile.name, kind: .countdown(seconds: window.duration), profile: profile, endsAt: window.end)
    }

    /// Pomodoro rest periods reopen the profile's apps. Websites stay blocked.
    private func syncBreakState() {
        guard let s = engine.current else { return }
        let resting: Bool
        if case .rest = engine.pomodoroPhase() { resting = true } else { resting = false }
        if resting == appsEnforced {
            apps.activate(AppPolicy.appsToClose(s.blocklist, resting: resting))
            appsEnforced = !resting
        }
    }

    /// Pulls blocked-page attempts logged by the native host and closes browsers whose extension isn't running.
    private func syncBrowsers() {
        let attempts = bridge.drainAttempts()
        guard let s = engine.current else { return }
        for a in attempts where a.at >= s.startedAt { try? engine.recordBlockedAttempt(target: a.target) }
        guard AppPolicy.blocksWebsites(s.blocklist) else { return }
        let now = Date()
        for id in apps.enforceExtension(required: AppPolicy.extensionBrowsers, isCompliant: { BrowserBridge.isCompliant(bridge.heartbeat(browser: $0), now: now) }) {
            try? engine.recordBlockedAttempt(target: "\(appName(id)) without extension")
        }
    }

    // MARK: Browsers

    var installedBrowsers: [(name: String, id: String)] {
        installedApps.filter { AppPolicy.extensionBrowsers.contains($0.id) }
    }

    enum ExtensionStatus { case live, incognitoOff, missing }
    func extensionStatus(_ browser: String) -> ExtensionStatus {
        guard let hb = bridge.heartbeat(browser: browser) else { return .missing }
        let age = Date().timeIntervalSince(hb.at)
        guard age >= -5, age <= 90 else { return .missing }
        return hb.incognitoAllowed ? .live : .incognitoOff
    }

    // MARK: Library

    func save(_ profile: Profile) {
        if let i = library.profiles.firstIndex(where: { $0.id == profile.id }) { library.profiles[i] = profile }
        else { library.profiles.append(profile) }
        saveLibrary()
    }

    func delete(_ profile: Profile) {
        library.profiles.removeAll { $0.id == profile.id }
        saveLibrary()
    }

    func saveLibrary() {
        do { try libraryStore.save(library) } catch { enforcementError = "Could not save profiles: \(error.localizedDescription)" }
    }

    func analytics() -> Analytics { Analytics(state: engine.state, now: engine.effectiveNow()) }

    // MARK: Enforcement

    func toggleGuard() {
        guard canQuit else { enforcementError = "The relaunch guard can't be changed during a Focus or Lockdown session."; return }
        do { if guardInstalled { LaunchGuard.uninstall() } else { try LaunchGuard.install() } }
        catch { enforcementError = "Background guard: \(error.localizedDescription)" }
        guardInstalled = LaunchGuard.isInstalled
    }

    /// No system files and no admin password: websites are blocked by the browser extension, and
    /// browsers it can't control are closed like any other blocked app.
    private func enforce(_ b: Blocklist) {
        apps.activate(AppPolicy.appsToClose(b)); appsEnforced = true
        enforcementError = nil
    }
    private func release() {
        apps.deactivate(); appsEnforced = false
    }

    // MARK: Display

    var shortTime: String {
        switch engine.pomodoroPhase() {
        case .work(_, let r)?, .rest(_, let r)?: return format(r)
        default: return format(engine.remaining() ?? engine.elapsed())
        }
    }
    var menuTitle: String { engine.current.map { "\($0.objective) — \(shortTime)" } ?? "No active session" }
    func format(_ t: TimeInterval) -> String {
        let s = Int(t); return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    func appName(_ id: String) -> String { installedApps.first { $0.id == id }?.name ?? id }
}
