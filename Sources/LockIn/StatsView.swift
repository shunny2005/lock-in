import SwiftUI
import LockInCore

struct StatsView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let _ = m.tick
        let a = m.analytics()
        let trend = a.trend(days: 14)
        let peak = max(trend.map(\.1).max() ?? 0, TimeInterval(m.library.dailyGoalMinutes * 60))
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 0) {
                    stat("Today", hm(a.today)); stat("This week", hm(a.week)); stat("This month", hm(a.month))
                    stat("Streak", "\(a.streak(goalMinutes: m.library.dailyGoalMinutes))d")
                }
                HStack(spacing: 0) {
                    stat("Completed", "\(a.completed)"); stat("Abandoned", "\(a.abandoned)"); stat("Longest", hm(a.longest))
                    Stepper(value: Binding(get: { m.library.dailyGoalMinutes }, set: { m.library.dailyGoalMinutes = $0; m.saveLibrary() }),
                            in: 15...720, step: 15) {
                        VStack(alignment: .leading) { Caption("Daily goal"); Text("\(m.library.dailyGoalMinutes)m").font(.title3.monospacedDigit()) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Caption("Last 14 days")
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(trend, id: \.0) { day, secs in
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(secs >= TimeInterval(m.library.dailyGoalMinutes * 60) ? Color.white.opacity(0.85) : Color.white.opacity(0.3))
                                    .frame(height: max(2, 90 * secs / max(peak, 1)))
                                Text(day.formatted(.dateTime.weekday(.narrow))).font(.system(size: 9)).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity)
                                .help("\(day.formatted(date: .abbreviated, time: .omitted)): \(hm(secs))")
                        }
                    }.frame(height: 110)
                }

                HStack(alignment: .top, spacing: 24) {
                    list("By profile", a.byCategory().prefix(6).map { ($0.0, hm($0.1)) })
                    list("By task", a.byTask().prefix(6).map { ($0.0, hm($0.1)) })
                    list("Most attempted", a.topDistractions().map { (m.appName($0.0), "\($0.1)×") })
                }
                Text("All data stays on this Mac in ~/Library/Application Support/LockIn. Only blocked domain/app identifiers are counted. Browsing content is never recorded.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }.padding(28)
        }
    }

    func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Caption(label); Text(value).font(.title3.monospacedDigit()) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    func list(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Caption(title)
            if rows.isEmpty { Text("—").foregroundStyle(.tertiary) }
            ForEach(rows, id: \.0) { k, v in
                HStack { Text(k).lineLimit(1); Spacer(); Text(v).foregroundStyle(.secondary).monospacedDigit() }.font(.caption)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    func hm(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}
