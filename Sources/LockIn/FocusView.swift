import SwiftUI
import LockInCore

enum Mode: String, CaseIterable { case timer = "Timer", stopwatch = "Stopwatch", pomodoro = "Pomodoro" }

struct FocusView: View {
    @EnvironmentObject var m: AppModel
    @State private var objective = ""
    @State private var profileID: UUID?
    @State private var minutes = 50
    @State private var mode: Mode = .timer
    @State private var intensity: Intensity = .focus
    @State private var askingToEnd = false

    var body: some View {
        let _ = m.tick
        VStack(spacing: 24) {
            if let s = m.engine.current { active(s) } else { idle }
            if let e = m.enforcementError {
                Text(e).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(28)
    }

    private var profile: Profile? { m.library.profiles.first { $0.id == profileID } ?? m.library.profiles.first }

    var idle: some View {
        VStack(spacing: 20) {
            Text(mode == .stopwatch ? "00:00:00" : m.format(TimeInterval(minutes * 60)))
                .font(.system(size: 64, weight: .thin, design: .monospaced)).foregroundStyle(.secondary)
            TextField("What are you working on?", text: $objective).textFieldStyle(.roundedBorder)
            HStack {
                Picker("Profile", selection: Binding(get: { profile?.id }, set: { id in
                    profileID = id
                    if let p = m.library.profiles.first(where: { $0.id == id }) { minutes = p.defaultMinutes; intensity = p.intensity }
                })) { ForEach(m.library.profiles) { Text($0.name).tag(Optional($0.id)) } }
                Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            }
            switch mode {
            case .timer:
                HStack {
                    ForEach([25, 50, 90], id: \.self) { n in
                        Button("\(n)m") { minutes = n }.buttonStyle(.bordered).tint(minutes == n ? .white : .gray)
                    }
                    Stepper("\(minutes) min", value: $minutes, in: 1...720)
                }
            case .pomodoro:
                Text("4 × 25 min work, 5 min breaks. App blocking pauses during breaks; websites stay blocked.")
                    .font(.caption).foregroundStyle(.secondary)
            case .stopwatch:
                Text("Runs until you stop it.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Intensity", selection: $intensity) {
                ForEach(Intensity.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.segmented)
            Text(blurb).font(.caption).foregroundStyle(.secondary)
            Button("Lock In") {
                guard var p = profile else { return }
                p.intensity = intensity
                let kind: SessionKind = switch mode {
                case .timer: .countdown(seconds: TimeInterval(minutes * 60))
                case .stopwatch: .stopwatch
                case .pomodoro: .pomodoro(work: 25 * 60, rest: 5 * 60, cycles: 4)
                }
                m.start(objective: objective.isEmpty ? p.name : objective, kind: kind, profile: p)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.return)
        }
        .onAppear { if let p = profile, profileID == nil { profileID = p.id; minutes = p.defaultMinutes; intensity = p.intensity } }
    }

    func active(_ s: Session) -> some View {
        VStack(spacing: 18) {
            Caption("\(s.intensity.rawValue) · \(s.profileName ?? "custom")")
            if let phase = m.engine.pomodoroPhase() {
                Text(phaseLabel(phase)).font(.callout).foregroundStyle(isRest(phase) ? .green : .secondary)
            }
            Text(m.shortTime).font(.system(size: 76, weight: .thin, design: .monospaced))
            Text(s.objective).font(.title3)
            if s.endsAt != nil, m.engine.pomodoroPhase() != nil, let r = m.engine.remaining() {
                Text("Session ends in \(m.format(r))").font(.caption).foregroundStyle(.secondary)
            }
            Text("Blocked attempts: \(s.blockedAttempts)").font(.caption).foregroundStyle(.secondary)
            endControls(s)
        }
    }

    @ViewBuilder func endControls(_ s: Session) -> some View {
        switch s.intensity {
        case .soft: Button(s.endsAt == nil ? "Stop" : "End session") { m.end() }
        case .focus:
            // Two confirmations: step 1 is local to the view, step 2 is recorded by the engine.
            if s.endRequestedAt != nil {
                Text("Are you sure?").font(.headline)
                HStack {
                    Button("Keep going") { try? m.engine.cancelEndRequest(); askingToEnd = false; m.tick += 1 }
                    Button("Yes, I'm sure", role: .destructive) { askingToEnd = false; m.end() }
                }
            } else if askingToEnd {
                Text("End this session early?").font(.headline)
                HStack {
                    Button("Keep going") { askingToEnd = false }
                    Button("End it") { try? m.engine.requestEnd(); m.tick += 1 }
                }
            } else {
                Button("End session…") { askingToEnd = true }
            }
        case .lockdown:
            if s.endsAt == nil { Button("Stop") { m.end() } }
            else { Text("Lockdown: this session ends when the timer does.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    /// Per-device enforcement status. The iPhone row stays honest about why it isn't connected.
    var footer: some View {
        let s = m.engine.current
        let a = m.analytics()
        return VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.3)
            HStack {
                Caption("Today \(m.format(a.today))")
                Spacer()
                Caption("Goal \(m.library.dailyGoalMinutes)m")
            }
            row("This Mac · apps", on: s != nil && m.appsEnforced, detail: s.map { "\($0.blocklist.apps.count) apps" })
            ForEach(m.installedBrowsers, id: \.id) { b in browserRow(b.name, b.id) }
            row("Safari · Firefox · other browsers", on: s != nil, detail: "closed during sessions")
            row("iPhone", on: false, detail: "Not available: needs a paid Apple Developer account")
            Toggle("Relaunch Lock In at login and if it's killed", isOn: Binding(get: { m.guardInstalled }, set: { _ in m.toggleGuard() }))
                .font(.caption).toggleStyle(.checkbox).disabled(!m.canQuit)
        }
    }

    func browserRow(_ name: String, _ id: String) -> some View {
        let status = m.extensionStatus(id)
        let detail = switch status {
        case .live: "extension live"
        case .incognitoOff: "turn on “Allow in Incognito”"
        case .missing: "extension not running"
        }
        return row("\(name) · websites", on: m.engine.current != nil && status == .live, detail: detail)
    }

    func row(_ label: String, on: Bool, detail: String?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(on ? Color.green : Color.gray.opacity(0.5)).frame(width: 7, height: 7)
            Text(label).font(.caption)
            Spacer()
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }

    func isRest(_ p: PomodoroPhase) -> Bool { if case .rest = p { return true }; return false }
    func phaseLabel(_ p: PomodoroPhase) -> String {
        switch p {
        case .work(let c, _): "Work · round \(c) of 4"
        case .rest(let c, _): "Break · after round \(c)"
        case .done: "Done"
        }
    }

    var blurb: String {
        switch intensity {
        case .soft: "Block by default. End any time."
        case .focus: "Ending asks you twice. Blocklist can't shrink. Quit is disabled."
        case .lockdown: "No early exit through the app. Emergency: lockinctl recover in Terminal."
        }
    }
}
