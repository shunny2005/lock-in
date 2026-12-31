import SwiftUI
import LockInCore

enum Tab: String, CaseIterable { case focus = "Focus", profiles = "Profiles", stats = "Stats" }

struct ContentView: View {
    @EnvironmentObject var m: AppModel
    @State private var tab: Tab = .focus

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280).padding(.vertical, 14)
            Divider().opacity(0.3)
            switch tab {
            case .focus: FocusView()
            case .profiles: ProfilesView()
            case .stats: StatsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.06))
    }
}

/// Section label used across tabs.
struct Caption: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text.uppercased()).font(.caption2).tracking(1.5).foregroundStyle(.secondary) }
}
