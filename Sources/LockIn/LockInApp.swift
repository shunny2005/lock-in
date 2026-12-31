import SwiftUI
import Carbon
import LockInCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    /// `swift run` launches a bare executable with no app bundle, which macOS treats as background-only:
    /// no Dock icon and no visible window unless we opt in.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { Self.showMainWindow() }
    }
    /// Brings the window to the desktop the user is looking at, rather than leaving it on another Space.
    static func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain {
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }
    /// Focus/Lockdown sessions keep the app (and its app-blocking) alive through Cmd-Q.
    /// Logout/shutdown still proceed: macOS never waits on us and state resumes on next launch.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        if reason == kAELogOut || reason == kAEReallyLogOut || reason == kAEShowRestartDialog || reason == kAEShowShutdownDialog {
            return .terminateNow
        }
        return MainActor.assumeIsolated { model?.canQuit ?? true } ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct LockInApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        Window("Lock In", id: "main") {
            ContentView().environmentObject(model)
                .frame(minWidth: 620, minHeight: 680)
                .preferredColorScheme(.dark)
                .onAppear { delegate.model = model }
        }
        MenuBarExtra {
            Text(model.menuTitle)
            OpenWindowButton()
            Divider()
            Button("Quit") { NSApp.terminate(nil) }.disabled(!model.canQuit)
        } label: {
            Image(systemName: model.engine.current == nil ? "lock.open" : "lock.fill")
            if model.engine.current != nil { Text(model.shortTime) }
        }
    }
}

/// Reopens the window if it was closed, then brings it forward.
struct OpenWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Open Lock In") {
            openWindow(id: "main")
            DispatchQueue.main.async { AppDelegate.showMainWindow() }
        }
    }
}
