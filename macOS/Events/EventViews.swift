import SwiftUI

private func eventPlatform(_ key: String) -> String {
    ["luogu":"洛谷", "atcoder":"AtCoder", "codeforces":"Codeforces", "nowcoder":"牛客",
     "leetcode":"LeetCode", "leetcode_cn":"力扣", "kattis":"Kattis", "codechef":"CodeChef"][key] ?? key
}

private struct EventStatus<T: Decodable & Sendable>: View {
    @Environment(Session.self) private var session
    @Environment(EventsStore.self) private var events
    let feed: EventFeed<T>
    var body: some View {
        if feed.failed {
            HStack {
                Label("更新失败", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if let date = feed.updated { Text("\(date, style: .relative)前更新") }
                Spacer()
                Button("重试", systemImage: "arrow.clockwise") { session.refresh() }
                    .buttonStyle(.glass)
                    .disabled(events.refreshing)
            }.font(.callout)
        } else if feed.value == nil {
            ProgressView("正在加载…").controlSize(.small)
        }
    }
}

struct ContestsView: View {
    @Environment(Session.self) private var session
    @Environment(EventsStore.self) private var events
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var filters = session.filters
        let all = EventContest.ordered(events.schedule.value?.contests ?? [])
        let platforms = Set(all.map(\.platform)).sorted()
        VStack(alignment: .leading, spacing: BoardMetrics.sectionSpacing) {
            HStack(spacing: BoardMetrics.itemSpacing) {
                NativeSegmentedControl(options: ContestPhase.allCases, selection: $filters.contestPhase) { $0.rawValue }
                    .fixedSize()
                    .accessibilityLabel("比赛状态")
                NativeGlassPopUp(title: "比赛平台", options: [""] + platforms, selection: $filters.contestPlatform) {
                    $0.isEmpty ? "全部平台" : eventPlatform($0)
                }
                .fixedSize()
                TextField("搜索比赛", text: $filters.contestSearch)
                    .boardField(shape: .capsule)
                Text("当地时间 · \(TimeZone.current.abbreviation() ?? TimeZone.current.identifier)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Button("清除筛选", systemImage: "arrow.counterclockwise") {
                    filters.contestPhase = .all
                    filters.contestSearch = ""
                    filters.contestPlatform = ""
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("清除筛选")
                .disabled(filters.contestPhase == .all && filters.contestSearch.isEmpty && filters.contestPlatform.isEmpty)
            }.padding(BoardMetrics.barPadding).boardSurface()
            EventStatus(feed: events.schedule)
            if events.schedule.value != nil {
                let text = filters.contestSearch.trimmingCharacters(in: .whitespacesAndNewlines)
                let matches = all.filter { contest in
                    (filters.contestPlatform.isEmpty || filters.contestPlatform == contest.platform) &&
                    (text.isEmpty || contest.name.localizedStandardContains(text) || eventPlatform(contest.platform).localizedStandardContains(text))
                }
                TimelineView(.everyMinute) { context in
                    let rows = matches.filter { contest in
                        guard contest.end > context.date else { return false }
                        switch filters.contestPhase {
                        case .all: return true
                        case .live: return contest.start <= context.date
                        case .upcoming: return contest.start > context.date
                        }
                    }
                    if rows.isEmpty {
                        ContentUnavailableView("暂无比赛", systemImage: "calendar.badge.clock", description: Text("没有符合当前条件的比赛，试试其他筛选条件。"))
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { row in
                                    EventRow(contest: row, now: context.date)
                                    Divider()
                                }
                            }
                            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: rows.map(\.id))
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, BoardMetrics.cardPadding).padding(.vertical, BoardMetrics.tightSpacing).boardSurface()
            } else { Spacer() }
        }
        .padding(BoardMetrics.pagePadding)
        .onChange(of: platforms) {
            if !filters.contestPlatform.isEmpty && !platforms.contains(filters.contestPlatform) {
                filters.contestPlatform = ""
            }
        }
    }
}

private struct EventRow: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let contest: EventContest
    let now: Date

    var body: some View {
        let live = contest.start <= now
        let target = live ? contest.end : contest.start
        HStack(spacing: 16) {
            VStack(spacing: 3) {
                Text(contest.start.formatted(.dateTime.month(.twoDigits).day(.twoDigits))).foregroundStyle(.secondary)
                Text(contest.start, style: .time).font(.headline)
            }.monospacedDigit().frame(minWidth: 70)
            VStack(alignment: .leading, spacing: 6) {
                Text(contest.name).font(.headline).textSelection(.enabled)
                HStack {
                    Text(eventPlatform(contest.platform)).foregroundStyle(Color.accentColor)
                    Text("·  \(Int(contest.duration_seconds / 60)) 分钟").foregroundStyle(.secondary)
                }.font(.callout)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(live ? "进行中 · 距结束" : "距开赛").font(.caption).foregroundStyle(live ? Color.green : .secondary)
                if target > now {
                    Text(timerInterval: now...target, countsDown: true)
                        .monospacedDigit().fontWeight(.medium)
                } else {
                    Text("已结束").monospacedDigit().fontWeight(.medium).foregroundStyle(.secondary)
                }
            }
            Button("打开比赛", systemImage: "arrow.up.right") {
                if let link = contest.link { session.openContest(link) }
            }.buttonStyle(.glass).disabled(contest.link == nil).help(contest.link ?? "暂无比赛链接")
        }.padding(.vertical, 16).padding(.horizontal, 8)
        .background(Color.accentColor.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 12))
        .contentShape(Rectangle()).onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: hovered)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: live)
    }
}

struct ReminderSettingsView: View {
    @Environment(EventsStore.self) private var events
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var appearance = BoardAppearance.shared

    var body: some View {
        VStack(alignment: .leading, spacing: BoardMetrics.itemSpacing) {
            Label("本机提醒与提示", systemImage: "bell").font(.headline)
            LabeledContent("比赛开始前提醒") {
                Toggle("比赛开始前提醒", isOn: Binding(get: { events.contestsEnabled }, set: { events.configure(contests: $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if events.contestsEnabled {
                LabeledContent("提前时间") {
                    NativeGlassPopUp(title: "提前时间", options: [5, 10, 15, 30, 60, 120],
                                     selection: Binding(get: { events.advance }, set: { events.configure(minutes: $0) })) { "\($0) 分钟" }
                        .fixedSize()
                }
            }
            LabeledContent("到期复习汇总 · 当地时间 09:00") {
                Toggle("到期复习汇总 · 当地时间 09:00", isOn: Binding(get: { events.reviewsEnabled }, set: { events.configure(reviews: $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider().opacity(0.55)
            LabeledContent("首页显示平台连接异常提示") {
                Toggle("首页显示平台连接异常提示", isOn: $appearance.showPlatformIssueBanner)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if events.contestsEnabled || events.reviewsEnabled {
                if events.denied {
                    Label("请前往系统设置 → 通知，允许 OIBoard 发送通知。应用内消息仍可查看。", systemImage: "bell.slash")
                } else if events.notificationError {
                    Label("部分提醒未能设置，请刷新后重试。", systemImage: "exclamationmark.triangle")
                }
            }
            Divider().opacity(0.55)
            Text("仅在有到期错题时提醒。退出应用后，只会发送上次同步时已安排的通知。")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(BoardMetrics.cardPadding).boardSurface()
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: events.contestsEnabled)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: events.reviewsEnabled)
    }
}

struct InboxView: View {
    @Environment(EventsStore.self) private var events
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("消息", systemImage: "bell").font(.title2.bold())
            EventStatus(feed: events.inbox)
            if let summary = events.inbox.value {
                EventReview(summary: summary, close: { dismiss() })
                Divider()
                Text("即将开赛").font(.headline)
                ScrollView {
                    EventUpcoming(items: summary.upcoming_contests, close: { dismiss() })
                }.frame(height: 230)
            }
        }.padding(18).frame(width: 370, alignment: .leading)
    }
}

private struct EventReview: View {
    @Environment(Session.self) private var session
    let summary: EventInbox
    var close: () -> Void = {}
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("到期复习 · \(summary.mistakes.due_today) 题").font(.headline)
                Text("未来三天另有 \(summary.mistakes.due_next_3_days) 题").foregroundStyle(.secondary)
            }
            Spacer()
            Button("查看复习", systemImage: "book") { close(); session.showDue() }
                .buttonStyle(.glass)
        }
    }
}

private struct EventUpcoming: View {
    @Environment(Session.self) private var session
    let items: [EventContest]
    var limit: Int? = nil
    let close: () -> Void

    var body: some View {
        let ordered = EventContest.ordered(items)
        TimelineView(.everyMinute) { context in
            let list = ordered.filter { $0.start > context.date }.prefix(limit ?? ordered.count)
            VStack(alignment: .leading, spacing: 11) {
                if list.isEmpty { Text("暂无即将开始的比赛").foregroundStyle(.secondary) }
                ForEach(list) { item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).fontWeight(.medium).lineLimit(1).help(item.name)
                            HStack(spacing: 5) {
                                Text(eventPlatform(item.platform)).lineLimit(1)
                                Text(item.start.formatted(date: .abbreviated, time: .shortened)).fixedSize()
                            }.font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("距开赛").font(.caption2).foregroundStyle(.secondary)
                            Text(timerInterval: context.date...item.start, countsDown: true)
                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                .monospacedDigit().multilineTextAlignment(.trailing)
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1).minimumScaleFactor(0.75).frame(width: 84)
                        }
                        Button("打开比赛", systemImage: "arrow.up.right") {
                            if let url = item.link { close(); session.openContest(url) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.small)
                        .disabled(item.link == nil)
                        .help(item.link ?? "暂无比赛链接")
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MenuSurface: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)? = nil

    private func closeMenu() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents
            ScrollView { contents }.frame(maxHeight: 560)
        }
        .frame(width: 386)
    }

    @ViewBuilder private var contents: some View {
        if session.signedIn {
            MenuContent(close: closeMenu)
        } else {
            VStack(spacing: 16) {
                Label("OIBoard", systemImage: "chart.xyaxis.line").font(.title2.bold())
                HStack {
                    Button("打开主窗口", systemImage: "macwindow") { closeMenu(); session.openPage(.growth) }
                        .buttonStyle(.glassProminent)
                    Button("退出", systemImage: "power") { NSApp.terminate(nil) }
                        .buttonStyle(.glass)
                }
            }.padding(24)
        }
    }
}


struct MenuContent: View {
    @Environment(EventsStore.self) private var events
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            highlights
            contests
            Divider()
            submissions
            Divider()
            HStack {
                Button("打开主窗口", systemImage: "macwindow") {
                    close(); session.openPage(.growth)
                }.buttonStyle(.glassProminent)
                Spacer()
                Button("退出", systemImage: "power") { NSApp.terminate(nil) }
                    .buttonStyle(.glass)
            }
        }.padding(18).frame(width: 386).fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: BoardMetrics.itemSpacing) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.gradient, in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("OIBoard").font(.system(size: 19, weight: .bold, design: .rounded))
                Text(session.username).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(session.username)
            }
            Spacer()
            Button { session.refresh() } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeating, isActive: events.refreshing && !reduceMotion)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(events.refreshing)
            .accessibilityLabel("刷新")
            .help("刷新")
        }
    }

    private var highlights: some View {
        VStack(spacing: 10) {
            EventStatus(feed: events.overview)
            EventStatus(feed: events.inbox)
            let stats = events.overview.value?.stats
            let review = events.inbox.value?.mistakes
            HStack(spacing: 0) {
                metric("今日 AC", stats?.today_ac, "题", "checkmark.circle.fill", .green)
                Divider()
                metric("连续 AC", stats?.streak, "天", "flame.fill", .orange)
                Divider()
                metric("到期复习", review?.due_today, "题", "book.fill", .indigo)
            }.fixedSize(horizontal: false, vertical: true)
            if let review {
                Divider()
                HStack {
                    Text("未来三天另有 \(review.due_next_3_days) 题").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("查看复习") { close(); session.showDue() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }.padding(.horizontal, 14)
            }
        }.padding(.vertical, 13)
        .background(
            LinearGradient(colors: [.mint.opacity(0.13), .orange.opacity(0.07), .indigo.opacity(0.14)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: BoardMetrics.innerCardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BoardMetrics.innerCardRadius, style: .continuous)
                .strokeBorder(.primary.opacity(0.07))
        )
    }

    private func metric(_ title: String, _ count: Int?, _ unit: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(.secondary)
            }.font(.callout.weight(.medium))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(count.map { $0.formatted() } ?? "—")
                    .font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.5).multilineTextAlignment(.center)
                Text(unit).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private var contests: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("最近比赛", systemImage: "calendar").font(.headline)
                Spacer()
                Button("全部比赛") { close(); session.openPage(.contests) }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            EventStatus(feed: events.schedule)
            if let items = events.schedule.value?.contests ?? events.inbox.value?.upcoming_contests {
                EventUpcoming(items: items, limit: 2, close: close)
            }
        }
    }

    private var submissions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("最近提交", systemImage: "paperplane").font(.headline)
                Spacer()
                Button("全部提交") { close(); session.openPage(.submissions) }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            EventStatus(feed: events.history)
            if let rows = events.history.value?.submissions {
                if rows.isEmpty { Text("暂无提交").foregroundStyle(.secondary) }
                ForEach(rows.indices.prefix(3), id: \.self) { index in
                    let row = rows[index]
                    let title = row.problem_title.isEmpty ? row.problem_id : row.problem_title
                    let tint: Color = row.verdict == "AC" ? .green : .orange
                    HStack(spacing: 10) {
                        Text(row.verdict).font(.system(.caption, design: .monospaced).bold())
                            .foregroundStyle(tint).frame(minWidth: 32).padding(.horizontal, 4).padding(.vertical, 3)
                            .background(tint.opacity(0.12), in: Capsule())
                        Text(title).lineLimit(1).help(title)
                        Spacer(minLength: 0)
                        Text(eventPlatform(row.platform)).font(.callout).foregroundStyle(.secondary).fixedSize()
                    }
                }
            }
        }
    }
}
