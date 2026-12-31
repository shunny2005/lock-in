import AppKit
import LockInCore

/// Enforces app blocking with public AppKit APIs only. Apps opened during a session are force-quit at
/// launch. Apps already running get a polite `terminate()`, which lets them show their own save dialogs.
/// Limitation: without Endpoint Security (restricted entitlement) a blocked app can flash briefly before it closes.
@MainActor
final class AppEnforcer {
    private var blocked: [String] = []
    private var countedLaunches: Set<pid_t> = []
    private var observers: [NSObjectProtocol] = []
    var onAttempt: (String) -> Void = { _ in }

    func activate(_ apps: [String]) {
        blocked = apps
        guard observers.isEmpty else { sweep(); return }
        let nc = NSWorkspace.shared.notificationCenter
        // "will launch" fires earliest, so a blocked app is stopped before it can draw its window.
        for name in [NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.handle(app, isLaunch: name != NSWorkspace.didActivateApplicationNotification) }
            })
        }
        sweep()
    }

    func deactivate() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []; blocked = []
    }

    /// Ask every currently running blocked app to quit (covers apps open before the session started).
    func sweep() {
        for app in NSWorkspace.shared.runningApplications { handle(app, isLaunch: false) }
    }

    private func handle(_ app: NSRunningApplication, isLaunch: Bool) {
        // The Minecraft game itself is a Java process launched from the launcher's runtime folder.
        let isMinecraftGame = app.executableURL?.path.contains("/Application Support/minecraft/runtime/") ?? false
        guard let id = isMinecraftGame ? "com.mojang.minecraftlauncher" : app.bundleIdentifier,
              !AppPolicy.violations(running: [RunningApp(bundleID: id, pid: app.processIdentifier)],
                                    blocked: blocked, selfID: Bundle.main.bundleIdentifier).isEmpty else { return }
        if isLaunch {
            // Just opened, so there's nothing unsaved to lose: stop it outright instead of letting it
            // reach its login or update screens. One launch posts two notifications; count it once.
            if countedLaunches.insert(app.processIdentifier).inserted { onAttempt(id) }
            app.forceTerminate()
            return
        }
        // Already open (possibly with unsaved work): ask politely and never force it.
        if !app.terminate() { app.hide() }
        // If it stays up (e.g. waiting on a save dialog) keep it out of the way but never kill it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if !app.isTerminated { app.hide() } }
    }

    /// Asks a browser to quit if it's running without a live Lock In extension. It's a normal quit, so closed
    /// tabs can be brought back with Cmd-Shift-T. A launch grace period lets the extension check in first,
    /// and a cooldown keeps us from re-asking while the browser is already showing its own quit flow.
    private var lastBrowserQuit: [String: Date] = [:]
    /// When each browser was first seen without a live extension. Waiting a little avoids quitting
    /// a browser in the moment after the Mac wakes, before the extension has checked in again.
    private var staleSince: [String: Date] = [:]
    func enforceExtension(required: [String], isCompliant: (String) -> Bool) -> [String] {
        var asked: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, required.contains(id) else { continue }
            if isCompliant(id) { staleSince[id] = nil; continue }
            let since = staleSince[id] ?? Date()
            staleSince[id] = since
            guard Date().timeIntervalSince(since) > 20,
                  Date().timeIntervalSince(app.launchDate ?? .distantPast) > 45,
                  Date().timeIntervalSince(lastBrowserQuit[id] ?? .distantPast) > 30 else { continue }
            lastBrowserQuit[id] = Date()
            app.terminate()
            asked.append(id)
        }
        return asked
    }

    static func installedApps() -> [(name: String, id: String)] {
        var dirs = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        // Steam and Epic install games one folder deep, outside /Applications.
        for library in [NSHomeDirectory() + "/Library/Application Support/Steam/steamapps/common", "/Users/Shared/Epic Games"] {
            dirs += ((try? FileManager.default.contentsOfDirectory(atPath: library)) ?? []).map { library + "/" + $0 }
        }
        var out: [(String, String)] = []
        for d in dirs {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") {
                if let id = Bundle(path: d + "/" + f)?.bundleIdentifier,
                   AppPolicy.isBlockable(id, selfID: Bundle.main.bundleIdentifier) {
                    out.append((String(f.dropLast(4)), id))
                }
            }
        }
        return out.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}
