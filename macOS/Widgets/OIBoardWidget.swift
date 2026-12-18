import SwiftUI
import WidgetKit

@main struct OIBoardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: BoardProvider()) { entry in
            BoardView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [.teal.opacity(0.13), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("OIBoard · 训练与比赛")
        .description("小号查看今日 AC，中号关注近期比赛，大号回顾提交热力图。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct BoardEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

private struct BoardProvider: TimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        let now = Date.now
        let effort = (0..<112).map { i in
            WidgetSnapshot.Effort(date: WidgetSnapshot.day(now.addingTimeInterval(-86400 * Double(i))),
                                  total_subs: i.isMultiple(of: 3) ? 0 : (i * 17 % 11))
        }
        let games = ["AtCoder Beginner Contest", "Codeforces Round", "力扣周赛"].enumerated().map { i, title in
            WidgetSnapshot.Contest(name: title, start_timestamp: now.timeIntervalSince1970 + 3600 + Double(i) * 86400,
                                   duration_seconds: 7200)
        }
        return BoardEntry(date: now, snapshot: .init(updated: now,
            stats: .init(today_ac: 4, today_subs: 9, streak: 12, total_ac: 386), effort: effort, contests: games))
    }

    private func readSnapshot() -> WidgetSnapshot? {
        guard let url = WidgetSnapshot.file else { return nil }
        return WidgetSnapshot.decode(try? Data(contentsOf: url))
    }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : BoardEntry(date: .now, snapshot: readSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        let now = Date.now
        let snapshot = readSnapshot()
        let boundary = WidgetSnapshot.nextDay(now)
        var dates: Set<Date> = [now, boundary]
        if context.family == .systemMedium {
            for contest in snapshot?.contests ?? [] {
                for date in [contest.start, contest.end] where date > now && date < boundary {
                    dates.insert(date)
                }
            }
        }
        let entries = dates.sorted().map { BoardEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600))))
    }
}

private struct BoardView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BoardEntry
    private var games: Bool { family == .systemMedium }

    var body: some View {
        Group {
            if let data = entry.snapshot {
                if games { schedule(data) }
                else if family == .systemLarge { activity(data) }
                else { today(data) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("OIBoard", systemImage: "chart.xyaxis.line").font(.headline)
                    Text("打开应用，同步训练和比赛数据").foregroundStyle(.secondary).font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(URL(string: games ? "oiboard://contests" : "oiboard://growth"))
        .privacySensitive()
    }

    private func today(_ data: WidgetSnapshot) -> some View {
        let current = WidgetSnapshot.day(data.updated) == WidgetSnapshot.day(entry.date)
        return VStack(alignment: .leading, spacing: 3) {
            Label(current ? "今日 AC" : "累计 AC", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(.teal).widgetAccentable()
            Spacer(minLength: 0)
            Text((current ? data.stats.today_ac : data.stats.total_ac).formatted())
                .font(.system(size: 46, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
            Spacer(minLength: 0)
            if current {
                Text("提交 \(data.stats.today_subs) 次 · 连续 \(data.stats.streak) 天")
            } else {
                Text("打开应用更新今日数据")
            }
            stamp(data)
        }.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func stamp(_ data: WidgetSnapshot) -> some View {
        let time = data.updated.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
        return Text("\(time) 更新").font(.caption2).foregroundStyle(.secondary)
    }

    private func schedule(_ data: WidgetSnapshot) -> some View {
        let list = data.activeContests(at: entry.date)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("近期比赛", systemImage: "trophy.fill").font(.headline).foregroundStyle(.orange).widgetAccentable()
                Spacer()
                stamp(data)
            }
            Spacer(minLength: 0)
            if list.isEmpty {
                Text(data.contests == nil ? "赛程同步失败，打开应用重试" : "暂无近期比赛")
                    .foregroundStyle(.secondary)
            }
            ForEach(list.indices, id: \.self) { i in
                let game = list[i]
                HStack {
                    Text(verbatim: game.name).fontWeight(.medium)
                    Spacer(minLength: 6)
                    if game.start <= entry.date {
                        Text("进行中").foregroundStyle(.teal).bold()
                    } else {
                        Text(game.start, format: .dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
                            .monospacedDigit().foregroundStyle(.secondary).layoutPriority(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }.font(.subheadline).lineLimit(1)
    }

    private func activity(_ data: WidgetSnapshot) -> some View {
        let counts = Dictionary(data.effort.map { ($0.date, $0.total_subs) }, uniquingKeysWith: max)
        let cells = (0..<112).map { index in
            let date = data.updated.addingTimeInterval(Double(index - 111) * 86400)
            return counts[WidgetSnapshot.day(date), default: 0]
        }
        let total = cells.reduce(0, +)
        let days = cells.filter { $0 > 0 }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("提交热力图", systemImage: "square.grid.3x3.fill").font(.headline).widgetAccentable()
                Spacer()
                stamp(data)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(total.formatted()).font(.system(size: 38, weight: .bold, design: .rounded))
                Text("次提交 · 活跃 \(days) 天").foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(0..<16, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { day in
                            tile(cells[week * 7 + day])
                        }
                    }
                }
            }
            .accessibilityLabel("截至 \(WidgetSnapshot.day(data.updated)) 的十六周提交趋势")
            HStack(spacing: 4) {
                Text("截至 \(WidgetSnapshot.day(data.updated)) · 16 周")
                Spacer()
                Text("少")
                ForEach([0, 1, 3, 6, 10], id: \.self) { tile($0).frame(width: 10, height: 10) }
                Text("多")
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
            Label("累计 AC \(data.stats.total_ac) 题", systemImage: "checkmark.seal.fill").font(.subheadline.bold())
        }
    }

    private func tile(_ count: Int) -> some View {
        let level = count >= 10 ? 1.0 : count >= 6 ? 0.8 : count >= 3 ? 0.6 : 0.35
        return RoundedRectangle(cornerRadius: 3)
            .fill(count > 0 ? Color.teal.opacity(level) : Color.secondary.opacity(0.13))
            .widgetAccentable(count > 0)
    }
}
