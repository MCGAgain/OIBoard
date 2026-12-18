import Charts
import SwiftUI

private extension GrowthLoad {
    @ViewBuilder var status: some View {
        if failed {
            HStack {
                Label("更新失败", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if let updated {
                    Text("上次更新：\(updated.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
                Button("重试", systemImage: "arrow.clockwise") { self.retry += 1 }
                    .buttonStyle(.glass)
            }
        } else if loading && value == nil {
            ProgressView("正在更新…").controlSize(.small)
        }
    }
}

private let growthPlatforms = ["codeforces": "Codeforces", "luogu": "洛谷", "acwing": "AcWing",
                               "atcoder": "AtCoder", "leetcode": "力扣"]

/// Lives only as long as this authenticated workspace.
@MainActor @Observable final class GrowthCache {
    fileprivate let overview = GrowthLoad<PreparedOverview>()
    fileprivate let tags = GrowthLoad<GrowthTags>()
    fileprivate let heat = GrowthLoad<PreparedHeat>()
}

struct GrowthView: View {
    let cache: GrowthCache
    @Environment(Session.self) private var session
    private var overview: GrowthLoad<PreparedOverview> { cache.overview }
    private var tags: GrowthLoad<GrowthTags> { cache.tags }
    private var heat: GrowthLoad<PreparedHeat> { cache.heat }
    @State private var year: Int?
    @State private var years: [Int] = []
    @State private var platform = "all"
    @State private var width: CGFloat = 1001

    private var sideBySide: Bool { width >= 1000 }
    private var mapWidth: CGFloat { sideBySide ? InsightRow.panelWidth(width) : width }
    private var selectedYear: Int { year ?? Int(GrowthCalendar.today().prefix(4)) ?? 0 }

    private var platforms: [String] {
        let standard = ["codeforces", "atcoder", "luogu", "acwing", "leetcode"]
        let others = overview.value?.data.stats.platforms.keys.filter { !standard.contains($0) && $0 != "leetcode_cn" } ?? []
        return standard + others.sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BoardMetrics.sectionSpacing) {
                GrowthControlsBar(overview: overview, platforms: platforms, width: width)
                overview.status
                if let data = overview.value?.data {
                    GrowthMetrics(data: data, width: width)
                }
                GrowthContests(compact: width < 710)
                if sideBySide {
                    InsightRow {
                        GrowthHeatPanel(
                            heat: heat,
                            platforms: platforms,
                            years: years,
                            selectedYear: selectedYear,
                            year: $year,
                            platform: $platform,
                            mapWidth: mapWidth,
                            sideBySide: true
                        )
                        GrowthAnalyticsPanel(
                            overview: overview,
                            tags: tags,
                            platforms: platforms,
                            mapWidth: mapWidth,
                            sideBySide: true
                        )
                    }
                } else {
                    GrowthHeatPanel(
                        heat: heat,
                        platforms: platforms,
                        years: years,
                        selectedYear: selectedYear,
                        year: $year,
                        platform: $platform,
                        mapWidth: mapWidth,
                        sideBySide: false
                    )
                    GrowthAnalyticsPanel(
                        overview: overview,
                        tags: tags,
                        platforms: platforms,
                        mapWidth: mapWidth,
                        sideBySide: false
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { proxy in
                // Publish only layout mode changes, not each pixel of a live resize.
                let size = proxy.size.width
                return [1496, 1216, 1000, 990, 881, 740, 710, 561, 540, 480].first { size >= CGFloat($0) }.map { CGFloat($0) } ?? 400
            } action: { width = $0 }
            .padding(BoardMetrics.pagePadding)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .task(id: [session.revision, overview.retry]) { [revision = session.revision, api = session.api] in
            await overview.fetch(revision: revision) { bypass in
                try await api.get("/api/stats/overview", fresh: bypass)
            }
            if !Task.isCancelled { session.report(.overview, failed: overview.failed, revision: revision) }
        }
        .task(id: [session.revision, tags.retry]) { [revision = session.revision, api = session.api] in
            await tags.fetch(revision: revision) { _ in
                try await api.get("/api/stats/tags")
            }
            if !Task.isCancelled { session.report(.tags, failed: tags.failed, revision: revision) }
        }
        .task(id: [String(session.revision), String(heat.retry), String(selectedYear), platform]) {
            [revision = session.revision, api = session.api] in
            let query = ["year": String(selectedYear), "platform": platform]
            await heat.fetch(revision: revision, query: query) { _ in
                try await api.get("/api/stats/heatmap", query: query)
            }
            if !Task.isCancelled { session.report(.heat, failed: heat.failed, revision: revision) }
            if !Task.isCancelled, let data = heat.value { years = data.available_years }
        }
    }
}

private struct GrowthControlsBar: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let overview: GrowthLoad<PreparedOverview>
    let platforms: [String]
    let width: CGFloat
    @State private var syncing = false
    @State private var syncMessage = ""
    @State private var dismissTask: Task<Void, Never>?

    private struct SyncResult: Decodable, Sendable { let success: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let data = overview.value?.data {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(platforms.prefix(5), id: \.self) { key in
                                health(key, data)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                // Keep sync status inline so vertical layout never shifts before/after sync.
                if !syncMessage.isEmpty {
                    Text(syncMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                }
                Button {
                    guard !syncing else { return }
                    dismissTask?.cancel()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { syncMessage = "" }
                    syncing = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .symbolEffect(.rotate, options: .repeating, isActive: syncing && !reduceMotion)
                        Text(syncing ? "同步中" : "同步")
                            .contentTransition(.opacity)
                    }
                    .frame(minWidth: 64)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .allowsHitTesting(!syncing)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: syncing)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: syncMessage)

            if let data = overview.value?.data, !data.issues.isEmpty, BoardAppearance.shared.showPlatformIssueBanner {
                HStack(spacing: BoardMetrics.itemSpacing) {
                    Label("部分平台连接异常：" + data.issues.map { growthPlatforms[$0.platform] ?? $0.platform }.joined(separator: "、"),
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("检查设置") { session.navigate(to: .settings) }.buttonStyle(.glass)
                    Button("关闭提示", systemImage: "xmark") {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                            BoardAppearance.shared.showPlatformIssueBanner = false
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .help("永久关闭此提示（可在「账号与设置 → 本机提醒」中重新开启）")
                    .accessibilityLabel("永久关闭平台连接异常提示")
                }
                .padding(BoardMetrics.barPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .boardSurface(radius: BoardMetrics.cardRadius)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .task(id: syncing) { if syncing { await sync() } }
        .onDisappear { dismissTask?.cancel() }
    }

    private func sync() async {
        defer { syncing = false }
        let message: String
        do {
            let result: SyncResult = try await session.api.send("/api/sync", body: ["platform": "all"])
            guard !Task.isCancelled else { return }
            message = result.success ? "已完成同步" : "同步失败，请重试"
            session.refresh()
        } catch {
            guard !Task.isCancelled else { return }
            message = "同步失败，请稍后重试"
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            syncMessage = message
        }
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                syncMessage = ""
            }
        }
    }

    private func health(_ key: String, _ data: GrowthOverview) -> some View {
        let info = data.platforms_status?.first { $0.platform == key }
        let state = info?.status == "ok" ? "正常" : info?.needsAttention == true ? "连接异常" : "未连接"
        let tint: Color = info?.status == "ok" ? .green : info?.needsAttention == true ? .orange : .secondary
        let name = growthPlatforms[key] ?? key
        let short = ["codeforces": "CF", "atcoder": "AT", "luogu": "LG", "acwing": "AW", "leetcode": "LC"]
        return Button { session.navigate(to: .settings) } label: {
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(width > 880 ? name : short[key] ?? key).fontWeight(.medium)
                if width > 560 { Text(data.stats.totals(key).ac.formatted()).foregroundStyle(.secondary) }
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.7)
        }.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.small)
            .help([name, state, info?.rating, info?.last_checked_at].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            .accessibilityLabel("\(name) · \(state) · AC \(data.stats.totals(key).ac) 题")
    }
}

private struct GrowthHeatPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let heat: GrowthLoad<PreparedHeat>
    let platforms: [String]
    let years: [Int]
    let selectedYear: Int
    @Binding var year: Int?
    @Binding var platform: String
    let mapWidth: CGFloat
    let sideBySide: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("提交热力图", systemImage: "square.grid.3x3.fill").font(.headline)
                Spacer()
                if mapWidth >= 740 { platformPicker.frame(maxWidth: 430) }
                NativeGlassPopUp(title: "年份", options: Set(years + [selectedYear]).sorted(by: >),
                                 selection: Binding(get: { selectedYear }, set: { year = $0 })) { "\($0.description) 年" }
                    .fixedSize()
            }
            if mapWidth < 740 {
                if mapWidth < 420 { platformPicker.fixedSize(horizontal: false, vertical: true) }
                else { platformPicker }
            }
            heat.status
            if sideBySide { Spacer(minLength: 0) }
            if let data = heat.value, data.year == selectedYear, heat.lastQuery["platform"] == platform {
                GrowthMap(grid: data.grid, platform: platform, height: sideBySide ? 224 : 166)
                    .id("\(platform)-\(selectedYear)")
                    .transition(.opacity)
            } else if heat.loading { Color.clear.frame(height: 160) }
            if sideBySide {
                Spacer(minLength: 0)
                if let grid = heat.value?.grid { annualSummary(grid) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: sideBySide ? .infinity : nil, alignment: .top)
        .growthPanel()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: heat.value?.year)
    }

    private func annualSummary(_ grid: GrowthHeat.Grid) -> some View {
        HStack(spacing: 0) {
            summary("全年提交", grid.days.reduce(0) { $0 + $1.count })
            Divider().frame(height: 28)
            summary("通过提交", grid.days.reduce(0) { $0 + ($1.ac_subs ?? $1.unique_ac) })
            Divider().frame(height: 28)
            summary("单日最高提交", grid.days.map(\.count).max() ?? 0)
        }
    }

    private func summary(_ name: String, _ value: Int) -> some View {
        VStack(spacing: 4) {
            Text(value, format: .number).font(.system(.title2, design: .rounded).bold())
            Text(name).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private var platformPicker: some View {
        NativeSegmentedControl(options: ["all"] + platforms, selection: $platform, distribution: .fillProportionally) { key in
            switch key {
            case "all": "全部"
            case "codeforces": "CF"
            default: growthPlatforms[key] ?? key
            }
        }
        .accessibilityLabel("热力图平台")
    }
}

private struct GrowthAnalyticsPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let overview: GrowthLoad<PreparedOverview>
    let tags: GrowthLoad<GrowthTags>
    let platforms: [String]
    let mapWidth: CGFloat
    let sideBySide: Bool
    @State private var selectedMode = Mode.curve
    @State private var displayedMode = Mode.curve
    @State private var showAll = false

    private enum Mode: String, CaseIterable, Identifiable {
        case curve = "累计 AC", daily = "每日提交", tags = "算法分类", platforms = "平台分布"
        var id: Self { self }
    }

    private var compactHeader: Bool { mapWidth < 460 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Keep NativeSegmentedControl bound to selectedMode while deferring chart mount by 1 frame
            // so AppKit's Liquid Glass thumb spring commits immediately at 120Hz without hitching.
            if compactHeader {
                VStack(alignment: .leading, spacing: 10) {
                    analyticsTitle
                    modePicker
                }
            } else {
                HStack(spacing: 12) {
                    analyticsTitle
                    Spacer(minLength: 8)
                    modePicker.fixedSize()
                }
            }

            ZStack(alignment: .topLeading) {
                analyticsContent
                    .id(displayedMode)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: displayedMode)
        }
        .frame(maxWidth: .infinity, maxHeight: sideBySide ? .infinity : nil, alignment: .top)
        .growthPanel()
        .task(id: selectedMode) {
            guard displayedMode != selectedMode else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                displayedMode = selectedMode
            }
        }
    }

    @ViewBuilder private var analyticsContent: some View {
        if displayedMode == .tags {
            ScrollView {
                tags.status
                if let values = tags.value?.tags {
                    GrowthRanking(title: "算法分类", icon: "tag", rows: values.prefix(showAll ? values.count : 10).map {
                        .init(name: $0.tag, ac: $0.ac_count, count: $0.total_count)
                    })
                    if values.count > 10 {
                        Button(showAll ? "收起" : "查看全部 \(values.count) 个标签") {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                                showAll.toggle()
                            }
                        }
                        .buttonStyle(.glass)
                        .padding(.top, 8)
                    }
                }
            }.frame(height: 275)
        } else if let prepared = overview.value {
            switch displayedMode {
            case .curve:
                GrowthCurve(samples: prepared.curve, total: prepared.data.stats.total_ac)
            case .daily:
                GrowthDaily(daily: prepared.dailyBuckets, weekly: prepared.weeklyBuckets)
            case .platforms:
                GrowthDistribution(rows: platformRows(prepared.data.stats), compact: mapWidth < 600)
            case .tags:
                EmptyView()
            }
        } else if overview.failed {
            Text("统计数据暂不可用").foregroundStyle(.secondary)
        }
    }

    private var analyticsTitle: some View {
        Label("统计分析", systemImage: "chart.bar.xaxis").font(.headline)
    }

    private var modePicker: some View {
        NativeSegmentedControl(options: Mode.allCases, selection: $selectedMode, distribution: .fillProportionally) { $0.rawValue }
            .accessibilityLabel("统计模式")
    }

    private func platformRows(_ stats: GrowthOverview.Stats) -> [GrowthRanking.Row] {
        platforms.compactMap { key in
            let counts = stats.totals(key)
            guard counts.total > 0 else { return nil }
            return .init(name: growthPlatforms[key] ?? key, ac: counts.ac, count: counts.total)
        }
    }
}

private extension View {
    func growthPanel() -> some View {
        padding(BoardMetrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading).boardSurface()
    }
}

private struct GrowthMetrics: View {
    let data: GrowthOverview
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 12) {
            if width >= 990 {
                HStack(spacing: 12) { primary; secondary }
            } else if width >= 540 {
                HStack(spacing: 12) { primary }
                HStack(spacing: 12) { secondary }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 164), spacing: 12)], spacing: 12) {
                    primary; secondary
                }
            }
        }.onAppear { appeared = true }
    }

    @ViewBuilder private var primary: some View {
        let stats = data.stats
        let split = ["codeforces", "atcoder", "luogu", "acwing", "leetcode"].map { stats.totals($0).ac }
        card("累计 AC", "checkmark.seal.fill", .blue, stats.total_ac, "题",
             "CF \(split[0]) · AT \(split[1]) · LG \(split[2])", "AW \(split[3]) · LC \(split[4])", badge: "全平台")
        card("今日 AC", "target", .green, stats.today_ac, "题",
             "AC \(stats.today_ac_subs ?? stats.today_ac) / \(stats.today_subs) 发", "今日正确率", rate: stats.rate)
        card("连续刷题", "flame.fill", .orange, stats.streak, "天", "连续 AC 打卡", "北京 04:00 换日", badge: "连刷")
    }

    @ViewBuilder private var secondary: some View {
        let code = data.local_code
        let current = code?.current(at: .now) == true
        let synced = data.last_sync_time ?? ""
        card("累计提交", "paperplane.fill", .purple, data.stats.total_subs, "发",
             "最近更新", synced.isEmpty ? "暂无同步记录" : synced, badge: "全量")
        card("本地代码", "chevron.left.forwardslash.chevron.right", .cyan, code?.total_lines ?? 0, "行",
             "今日 +\(current ? code?.today_lines ?? 0 : 0) · \(current ? code?.today_files ?? 0 : 0) 文件",
             "C \(code?.c_lines ?? 0) · C++ \(code?.cpp_lines ?? 0) · Java \(code?.java_lines ?? 0)",
             badge: code?.has_data == true ? "已同步" : "待连接")
    }

    private func card(_ title: String, _ icon: String, _ tint: Color, _ value: Int, _ unit: String,
                      _ note: String, _ detail: String, badge: String = "今日", rate: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(tint.gradient)
                Text(title).font(.headline)
                Spacer(minLength: 0)
                Text(badge).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Text(value.formatted()).font(.system(size: 31, weight: .bold, design: .rounded))
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
                    .animation(reduceMotion ? nil : .snappy, value: value)
                Text(unit).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let rate {
                    ZStack {
                        Circle().stroke(tint.opacity(0.15), lineWidth: 4)
                        Circle().trim(from: 0, to: appeared ? rate : 0)
                            .stroke(tint.gradient, style: .init(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .smooth(duration: 0.52), value: appeared ? rate : 0)
                        Text(rate.formatted(.percent.precision(.fractionLength(0)))).font(.caption.bold())
                    }.frame(width: 37, height: 37).accessibilityLabel("今日正确率 \(rate.formatted(.percent))")
                }
            }.frame(height: 41)
            Text(note).font(.callout).help(note)
            Text(detail).font(.caption).foregroundStyle(.secondary).help(detail)
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(BoardMetrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
        .boardSurface().accessibilityElement(children: .combine)
    }
}

private struct GrowthContests: View {
    @Environment(Session.self) private var session
    let compact: Bool

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let schedule = session.events.schedule
            let events = schedule.value?.contests ?? session.events.inbox.value?.upcoming_contests ?? []
            let upcoming = EventContest.ordered(events).filter { $0.end > tick.date }
            if !upcoming.isEmpty || schedule.failed {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("近期比赛", systemImage: "trophy.fill").font(.headline)
                        Text(schedule.failed ? "更新失败" : "\(upcoming.count) 场待打").foregroundStyle(.secondary)
                        Spacer()
                        Button("全部比赛", systemImage: "arrow.right") { session.navigate(to: .contests) }
                            .buttonStyle(.glass)
                    }
                    let layout = compact ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                    layout {
                        ForEach(upcoming.prefix(3)) { item in
                            GrowthContest(item: item, now: tick.date, compact: compact)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: !compact)
                }.growthPanel()
            }
        }
    }
}

private struct GrowthContest: View {
    @Environment(Session.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let item: EventContest
    let now: Date
    let compact: Bool

    var body: some View {
        let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(BoardMetrics.innerCardRadius)), isUniform: true)
        Button {
            if let link = item.link { session.openContest(link) } else { session.navigate(to: .contests) }
        } label: {
            let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            layout {
                HStack {
                    Text(growthPlatforms[item.platform] ?? item.platform).font(.caption.bold()).foregroundStyle(.tint)
                    if !compact, let rules = item.rule_type, !rules.isEmpty {
                        Spacer()
                        Text(rules).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
                Text(item.name).fontWeight(.medium).lineLimit(compact ? 1 : 2).frame(maxWidth: .infinity, alignment: .leading)
                if !compact { Spacer(minLength: 0) }
                HStack(spacing: 6) {
                    Text(item.start.formatted(.dateTime.month(.twoDigits).day().hour().minute()))
                    if item.start <= now { Text("进行中").foregroundStyle(.green) }
                    else { Text(item.start, style: .relative).foregroundStyle(.orange) }
                    Image(systemName: "arrow.up.right").offset(x: hovered && !reduceMotion ? 2 : 0)
                }.font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity, alignment: .topLeading)
            .foregroundStyle(hovered ? Color.accentColor : Color.primary)
            .background {
                shape.fill(
                    scheme == .dark
                        ? Color.white.opacity(hovered ? 0.11 : 0.055)
                        : Color.white.opacity(hovered ? 0.68 : 0.42)
                )
                .overlay {
                    shape.stroke(
                        scheme == .dark
                            ? Color.white.opacity(hovered ? 0.22 : 0.10)
                            : Color.white.opacity(hovered ? 0.92 : 0.60),
                        lineWidth: 1
                    )
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(item.name)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
    }
}

private struct GrowthRanking: View {
    struct Row: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let ac, count: Int
    }
    let title, icon: String
    let rows: [Row]

    var body: some View {
        let maximum = max(1, rows.map(\.ac).max() ?? 0)
        VStack(alignment: .leading, spacing: 13) {
            Label(title, systemImage: icon).font(.headline)
            if rows.isEmpty { Text("暂无数据").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                VStack(spacing: 5) {
                    HStack {
                        Text(row.name).lineLimit(1).help(row.name)
                        Spacer()
                        Text("AC \(row.ac) 题 · 提交 \(row.count) 次").foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressView(value: Double(row.ac), total: Double(maximum))
                        .tint(.teal).accessibilityHidden(true)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

private struct GrowthDistribution: View {
    let rows: [GrowthRanking.Row]
    let compact: Bool
    @State private var hoverID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let colors: [Color] = [.blue, .purple, .green, .indigo, .orange, .teal]

    var body: some View {
        let total = rows.reduce(0) { $0 + $1.ac }
        let layout = compact ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 24))
        if rows.isEmpty { Text("暂无提交").foregroundStyle(.secondary) }
        else {
            layout {
                if total > 0 {
                    Chart(rows.enumerated(), id: \.element.id) { i, row in
                        SectorMark(angle: .value("AC", row.ac), innerRadius: .ratio(0.68),
                                   outerRadius: .ratio(hoverID == row.id ? 1 : 0.93), angularInset: 1.4)
                            .cornerRadius(4).foregroundStyle(colors[i % colors.count].gradient)
                            .accessibilityLabel(row.name)
                    }
                    .frame(width: 196, height: 196)
                    .overlay {
                        VStack {
                            if let hoverID, let row = rows.first(where: { $0.id == hoverID }) {
                                Text(row.name).font(.caption)
                                Text(row.ac.formatted()).font(.title.bold())
                            } else { Text("累计 AC").font(.caption); Text(total.formatted()).font(.title.bold()) }
                        }.frame(width: 110).minimumScaleFactor(0.6)
                    }
                }
                VStack(spacing: 8) {
                    ForEach(rows.enumerated(), id: \.element.id) { i, row in
                        HStack {
                            Circle().fill(colors[i % colors.count]).frame(width: 9, height: 9)
                            Text(row.name)
                            Spacer()
                            Text("\(row.ac) 题 · \(row.count) 发").foregroundStyle(.secondary)
                            Text((Double(row.ac) / Double(max(1, total))).formatted(.percent.precision(.fractionLength(1))))
                                .frame(minWidth: 54, alignment: .trailing)
                        }.monospacedDigit().padding(6)
                            .background(.primary.opacity(hoverID == row.id ? 0.06 : 0), in: .rect(cornerRadius: 8))
                            .contentShape(Rectangle()).onHover { active in
                                if active { hoverID = row.id } else if hoverID == row.id { hoverID = nil }
                            }
                    }
                }
            }.animation(reduceMotion ? nil : .snappy(duration: 0.2), value: hoverID)
        }
    }
}
