import Foundation
import LockInCore

let args = Array(CommandLine.arguments.dropFirst())
func die(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }

// Chrome invokes native hosts with the extension origin as the first argument.
if args.first?.hasPrefix("chrome-extension://") == true { NativeHost.run() }

let support = BrowserBridge.defaultDir.appendingPathComponent("state.json")
do {
    switch args.first {
    case "recover":
        // Documented emergency path: stops the app (and its relaunch agent) and ends the session.
        for command in [["/bin/launchctl", "bootout", "gui/\(getuid())/dev.lockin.guard"], ["/usr/bin/pkill", "-x", "LockIn"]] {
            let p = Process(); p.executableURL = URL(fileURLWithPath: command[0]); p.arguments = Array(command.dropFirst())
            p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
        }
        try SessionEngine(store: JSONStore(url: support)).emergencyEnd()
        print("Lock In stopped and any session ended. The browser extension unblocks within a few seconds.")
    case "status":
        let engine = try SessionEngine(store: JSONStore(url: support))
        if let s = engine.current { print("\(s.intensity.rawValue) '\(s.objective)' remaining=\(Int(engine.remaining() ?? -1))s") } else { print("idle") }
    case "install-browser-host":
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().path
        let written = try NativeHost.install(executable: exe)
        if written.isEmpty { die("No supported Chromium browser profile folder found.") }
        written.forEach { print("wrote \($0)") }
        print("Extension ID: \(NativeHost.extensionID). Load extension/ unpacked from chrome://extensions.")
    case "uninstall-browser-host":
        NativeHost.uninstall().forEach { print("removed \($0)") }
    default:
        print("usage: lockinctl status | install-browser-host | uninstall-browser-host | recover")
    }
} catch { die("error: \(error)") }
