import SwiftUI
import LockInCore

struct ProfilesView: View {
    @EnvironmentObject var m: AppModel
    @State private var selection: UUID?

    var body: some View {
        HSplitView {
            List(selection: $selection) {
                ForEach(m.library.profiles) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name)
                        Text("\(p.intensity.rawValue) · \(p.defaultMinutes)m\(p.schedules.isEmpty ? "" : " · scheduled")")
                            .font(.caption).foregroundStyle(.secondary)
                    }.tag(p.id)
                }
            }
            .frame(minWidth: 150, maxWidth: 200)
            .safeAreaInset(edge: .bottom) {
                Button("New profile") {
                    let p = Profile(name: "New profile", blocklist: Blocklist(name: "New", domains: Library.social), defaultMinutes: 50, intensity: .focus)
                    m.save(p); selection = p.id
                }.padding(8)
            }
            if let p = m.library.profiles.first(where: { $0.id == selection }) {
                ProfileEditor(profile: p).id(p.id)
            } else {
                Text("Select a profile").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct ProfileEditor: View {
    @EnvironmentObject var m: AppModel
    @State var profile: Profile
    @State private var domains = ""
    @State private var allowed = ""
    @State private var sections = ""
    @State private var scheduled = false
    @State private var schedule = Schedule(weekdays: Set(1...7), startMinute: 23 * 60, endMinute: 7 * 60)

    var body: some View {
        Form {
            TextField("Name", text: $profile.name)
            Picker("Intensity", selection: $profile.intensity) {
                ForEach(Intensity.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Stepper("Default duration: \(profile.defaultMinutes) min", value: $profile.defaultMinutes, in: 5...720, step: 5)
            Section("Blocked websites (one per line)") {
                TextEditor(text: $domains).font(.system(.caption, design: .monospaced)).frame(height: 90)
            }
            Section("Blocked sections, e.g. youtube.com/shorts (browser extension)") {
                TextEditor(text: $sections).font(.system(.caption, design: .monospaced)).frame(height: 70)
            }
            Section("Always allowed (overrides the blocklist)") {
                Toggle("Allow only these sites", isOn: $profile.blocklist.allowOnly)
                TextEditor(text: $allowed).font(.system(.caption, design: .monospaced)).frame(height: 50)
            }
            Section("Blocked apps (\(profile.blocklist.apps.count))") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(m.installedApps, id: \.id) { app in
                            Toggle(app.name, isOn: Binding(
                                get: { profile.blocklist.apps.contains(app.id) },
                                set: { on in
                                    profile.blocklist.apps.removeAll { $0 == app.id }
                                    if on { profile.blocklist.apps.append(app.id) }
                                }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 120)
            }
            Section("Schedule") {
                Toggle("Start automatically", isOn: $scheduled)
                if scheduled {
                    HStack {
                        minutePicker("From", $schedule.startMinute)
                        minutePicker("to", $schedule.endMinute)
                    }
                    HStack {
                        ForEach(1...7, id: \.self) { d in
                            Toggle(Calendar.current.veryShortWeekdaySymbols[d - 1], isOn: Binding(
                                get: { schedule.weekdays.contains(d) },
                                set: { if $0 { schedule.weekdays.insert(d) } else { schedule.weekdays.remove(d) } }))
                            .toggleStyle(.button)
                        }
                    }
                    Text("Starts at the window's start and ends at its end.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Delete", role: .destructive) { m.delete(profile) }
                Spacer()
                Button("Save") { save() }.buttonStyle(.borderedProminent).keyboardShortcut("s")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            domains = profile.blocklist.domains.joined(separator: "\n")
            allowed = profile.allowedDomains.joined(separator: "\n")
            sections = profile.blocklist.paths.joined(separator: "\n")
            if let s = profile.schedules.first { scheduled = true; schedule = s }
        }
    }

    func minutePicker(_ label: String, _ minute: Binding<Int>) -> some View {
        DatePicker(label, selection: Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minute.wrappedValue * 60)) },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minute.wrappedValue = c.hour! * 60 + c.minute! }),
            displayedComponents: .hourAndMinute)
    }

    func save() {
        let lines = { (s: String) in s.split(whereSeparator: \.isNewline).compactMap { Hosts.normalize(String($0)) } }
        // A website line with a path ("youtube.com/shorts") is a section, not the whole site.
        let siteLines = domains.split(whereSeparator: \.isNewline).map(String.init)
        profile.blocklist.domains = siteLines.filter { normalizePath($0) == nil }.compactMap(Hosts.normalize)
        let movedSections = siteLines.compactMap(normalizePath)
        profile.blocklist.name = profile.name
        profile.allowedDomains = lines(allowed)
        profile.blocklist.paths = Array(Set(sections.split(whereSeparator: \.isNewline).compactMap { normalizePath(String($0)) } + movedSections)).sorted()
        profile.schedules = scheduled && !schedule.weekdays.isEmpty ? [schedule] : []
        m.save(profile)
    }
}
