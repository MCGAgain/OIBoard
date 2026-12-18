import SwiftUI
import Charts

/// Give both panels exactly the same proposal, including when a filter wraps.
struct InsightRow: Layout {
    static let spacing: CGFloat = 16
    static func panelWidth(_ width: CGFloat) -> CGFloat { max(0, width - spacing) / 2 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 1040
        let child = ProposedViewSize(width: Self.panelWidth(width), height: nil)
        let height = subviews.reduce(CGFloat(360)) { max($0, $1.sizeThatFits(child).height) }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = Self.panelWidth(bounds.width)
        for (index, panel) in subviews.enumerated() {
            panel.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + Self.spacing), y: bounds.minY),
                        anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

nonisolated struct GrowthMapGeometry {
    let bounds: CGRect
    let pitch: CGFloat

    init(width: CGFloat, maxHeight: CGFloat, columns: Int) {
        let available = max(0, width - 25)
        pitch = min(available / CGFloat(max(1, columns)), max(0, maxHeight - 20) / 7)
        let span = CGFloat(columns) * pitch
        bounds = CGRect(x: 25 + (available - span) / 2, y: min(20, maxHeight),
                        width: span, height: 7 * pitch)
    }

    func cell(_ slot: Int) -> CGRect {
        let inset = min(1, pitch * 0.1)
        return CGRect(x: bounds.minX + CGFloat(slot / 7) * pitch,
                      y: bounds.minY + CGFloat(slot % 7) * pitch, width: pitch, height: pitch)
            .insetBy(dx: inset, dy: inset)
    }

    func hit(_ point: CGPoint, grid: GrowthHeat.Grid) -> Int? {
        guard pitch > 0, bounds.contains(point) else { return nil }
        let column = Int((point.x - bounds.minX) / pitch)
        let row = Int((point.y - bounds.minY) / pitch)
        let index = column * 7 + row - grid.offset
        guard row < 7, grid.days.indices.contains(index), cell(column * 7 + row).contains(point) else { return nil }
        return index
    }
}

// Give the canvas only the height the seven rows actually need.
private struct GrowthMapLayout: Layout {
    let columns: Int
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let idealWidth = 25 + CGFloat(columns) * max(0, maxHeight - 20) / 7
        let width = min(proposal.width ?? idealWidth, idealWidth)
        let geometry = GrowthMapGeometry(width: width, maxHeight: maxHeight, columns: columns)
        return CGSize(width: width, height: geometry.bounds.maxY)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct GrowthMap: View {
    @Environment(Session.self) private var session
    let grid: GrowthHeat.Grid
    let platform: String
    let height: CGFloat
    @State private var hover: Int?
    @State private var position = 0
    @FocusState private var focused: Bool

    @Environment(\.colorScheme) private var scheme
    private var palette: [Color] {
        let colors: [Int] = scheme == .dark ? [0x0e4429, 0x006d32, 0x26a641, 0x39d353]
                                            : [0x9be9a8, 0x40c463, 0x30a14e, 0x216e39]
        return [.primary.opacity(0.075)] + colors.map {
            Color(red: Double($0 >> 16) / 255, green: Double(($0 >> 8) & 255) / 255, blue: Double($0 & 255) / 255)
        }
    }

    private var selected: Int? { hover ?? (focused ? position : nil) }

    private func describe(_ index: Int) -> String {
        guard grid.days.indices.contains(index) else { return "暂无数据" }
        let day = grid.days[index]
        let ac = day.ac_subs.map { " · AC \($0) 次" } ?? ""
        return "\(day.date)   提交 \(day.count) 次\(ac) · 通过 \(day.unique_ac) 题"
    }

    var body: some View {
        let thresholds = grid.thresholds
        let colors = palette
        let tips = ["0", "1–\(thresholds[0])", "\(thresholds[0] + 1)–\(thresholds[1])",
                    "\(thresholds[1] + 1)–\(thresholds[2])", "≥\(thresholds[2] + 1)"]
        VStack(alignment: .leading, spacing: 8) {
            GrowthMapLayout(columns: grid.columns, maxHeight: height) {
                GeometryReader { proxy in
                    let layout = GrowthMapGeometry(width: proxy.size.width, maxHeight: proxy.size.height,
                                                   columns: grid.columns)
                    Canvas { context, _ in
                        guard layout.pitch > 0 else { return }
                        if layout.pitch >= 7 {
                            for (row, label) in ["一", "", "三", "", "五", "", "日"].enumerated() where !label.isEmpty {
                                let weekday = Text(label).font(.caption).foregroundStyle(.secondary)
                                context.draw(weekday, at: CGPoint(x: layout.bounds.minX - 16, y: layout.cell(row).midY))
                            }
                        }
                        var nextLabelX = layout.bounds.minX
                        for (i, day) in grid.days.enumerated() {
                            let rect = layout.cell(i + grid.offset)
                            if day.date.hasSuffix("-01"), rect.minX >= nextLabelX,
                               let month = Int(day.date.dropFirst(5).prefix(2)) {
                                let label = context.resolve(Text("\(month)月").font(.caption).foregroundStyle(.secondary))
                                let end = rect.minX + label.measure(in: proxy.size).width
                                if end <= layout.bounds.maxX {
                                    context.draw(label, at: CGPoint(x: rect.minX, y: 8), anchor: .leading)
                                    nextLabelX = end + 5
                                }
                            }
                            let path = Path(roundedRect: rect, cornerRadius: min(2.5, rect.width * 0.25))
                            let level = day.count == 0 ? 0 : 1 + thresholds.prefix { day.count > $0 }.count
                            context.fill(path, with: .color(colors[level]))
                            context.stroke(path, with: .color(.primary.opacity(0.08)), lineWidth: min(0.8, rect.width * 0.1))
                            if i == selected { context.stroke(path, with: .color(.primary), lineWidth: 1.5) }
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hover = layout.hit(point, grid: grid) }
                        else { hover = nil }
                    }
                    .onTapGesture { point in
                        if let index = layout.hit(point, grid: grid) { open(index) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .focusable()
            .focused($focused)
            .onKeyPress(.leftArrow) { move(-7) }
            .onKeyPress(.rightArrow) { move(7) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.return) { open(selected ?? position); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("年度提交热力图")
            .accessibilityValue(describe(position))
            .accessibilityHint("用方向键选择日期，按回车键查看提交")
            .accessibilityAdjustableAction { direction in _ = move(direction == .increment ? 1 : -1) }
            .accessibilityAction { open(position) }
            HStack {
                if let selected { Text(describe(selected)).monospacedDigit() }
                else {
                    let active = grid.days.filter { $0.count > 0 }.count
                    Text(active == 0 ? "这一年暂无提交" : "\(grid.days.first?.date.prefix(4) ?? "") 年活跃 \(active) 天 · 点击方格查看当天提交")
                }
                Spacer()
                Text("少")
                ForEach(colors.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(colors[i]).frame(width: 11, height: 11).help(tips[i] + " 发")
                }
                Text("多")
            }.foregroundStyle(.secondary).font(.callout)
        }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        hover = nil
        position = max(0, min(grid.days.count - 1, position + delta))
        return .handled
    }

    private func open(_ index: Int) {
        guard grid.days.indices.contains(index) else { return }
        position = index
        session.showSubmissions(date: grid.days[index].date, platform: platform)
    }
}

struct GrowthCurve: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let samples: [GrowthOverview.Sample]
    let total: Int
    @State private var smooth = true
    @State private var hover: Int?

    private var selection: GrowthOverview.Sample? {
        guard let hover, samples.indices.contains(hover) else { return nil }
        return samples[hover]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("累计 AC", systemImage: "chart.xyaxis.line").font(.headline)
                Text("全部平台 · 去重题数").foregroundStyle(.secondary)
                Spacer()
                NativeSegmentedControl(options: [true, false], selection: $smooth) { $0 ? "平滑" : "阶梯" }
                    .fixedSize()
                    .accessibilityLabel("曲线样式")
            }
            if samples.count > 1 {
                if let point = selection ?? samples.last {
                    Text("\(point.date)   累计 \(point.ac) 题 · 首次通过 \(point.new_ac) 题")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                chart.frame(height: 216)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: smooth)
            } else {
                Text(total > 0 ? "已累计通过 \(total) 题，暂无更多趋势数据" : "首次通过题目后，这里会显示成长曲线")
                    .foregroundStyle(.secondary).padding(.vertical)
            }
        }
    }

    private struct PlotPoint {
        let index: Int
        let sample: GrowthOverview.Sample
        let baseline: Double
        let value: Double
        var description: String { "累计 \(sample.ac) 题，首次通过 \(sample.new_ac) 题" }
    }

    private var chart: some View {
        let start = Double(samples.first?.ac ?? 0)
        let lower = max(0, start - max(1, (Double(total) - start) * 0.08))
        let upper = max(lower + 1, Double(total))
        let ticks = Array(stride(from: 0, to: samples.count, by: max(1, samples.count / 6)))
        let points = samples.enumerated().lazy.map { [smooth] index, sample in
            PlotPoint(index: index, sample: sample, baseline: lower,
                      value: smooth ? sample.smooth : Double(sample.ac))
        }
        return Chart {
            AreaPlot(points, x: .value("天", \.index), yStart: .value("下限", \.baseline),
                     yEnd: .value("累计 AC", \.value))
                .interpolationMethod(smooth ? .monotone : .stepEnd)
                .foregroundStyle(LinearGradient(colors: [.teal.opacity(0.25), .teal.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            LinePlot(points, x: .value("天", \.index), y: .value("累计 AC", \.value))
                .accessibilityLabel(\.sample.date)
                .accessibilityValue(\.description)
                .interpolationMethod(smooth ? .monotone : .stepEnd)
                .foregroundStyle(.teal)
            if let point = selection, let hover {
                RuleMark(x: .value("选中日期", hover)).foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("选中日期", hover), y: .value("真实题数", Double(point.ac)))
                    .foregroundStyle(.teal)
            }
        }
        .chartYScale(domain: lower...upper)
        .chartXScale(domain: 0...max(1, samples.count - 1))
        .chartXAxis {
            AxisMarks(values: ticks) { tick in
                if let index = tick.as(Int.self), samples.indices.contains(index) {
                    AxisValueLabel { Text(String(samples[index].date.suffix(5))) }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(minimumStride: 1, desiredCount: 5)) }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let location) = phase, let plot = proxy.plotFrame,
                          geometry[plot].contains(location),
                          let x = proxy.value(atX: location.x - geometry[plot].minX, as: Double.self) else {
                        hover = nil
                        return
                    }
                    hover = Int(x.rounded())
                }
            }
        }
    }
}

struct GrowthDaily: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let daily: [GrowthOverview.DailyBucket]
    let weekly: [GrowthOverview.WeeklyBucket]
    @State private var granularity = Granularity.daily
    @State private var pageOffset = 0
    @State private var hoveredID: String?

    private enum Granularity: String, CaseIterable, Hashable {
        case daily = "按日"
        case weekly = "按周"
    }

    private static let dailyWindowCount = 30
    private static let weeklyWindowCount = 26

    private var totalDailyPages: Int {
        max(1, (daily.count + Self.dailyWindowCount - 1) / Self.dailyWindowCount)
    }

    private var visibleDaily: [GrowthOverview.DailyBucket] {
        guard !daily.isEmpty else { return [] }
        let clampedOffset = min(max(0, pageOffset), totalDailyPages - 1)
        let end = max(0, daily.count - clampedOffset * Self.dailyWindowCount)
        let start = max(0, end - Self.dailyWindowCount)
        return Array(daily[start..<end])
    }

    private var visibleWeekly: [GrowthOverview.WeeklyBucket] {
        if weekly.count <= Self.weeklyWindowCount { return weekly }
        return Array(weekly.suffix(Self.weeklyWindowCount))
    }

    private var activeSummary: (label: String, total: Int, ac: Int)? {
        switch granularity {
        case .daily:
            let slice = visibleDaily
            guard let item = hoveredID.flatMap({ id in slice.first { $0.id == id } }) ?? slice.last else { return nil }
            return (item.dateString, item.totalSubs, item.uniqueAC)
        case .weekly:
            let slice = visibleWeekly
            guard let item = hoveredID.flatMap({ id in slice.first { $0.id == id } }) ?? slice.last else { return nil }
            return ("周 \(item.label)", item.totalSubs, item.uniqueAC)
        }
    }

    var body: some View {
        if let summary = activeSummary {
            let share = Double(summary.ac) / Double(max(1, summary.total))
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text("\(summary.label)   提交 \(summary.total) 次 · AC \(summary.ac) 题 · 过题占比 \(share.formatted(.percent.precision(.fractionLength(0))))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .contentTransition(.numericText())
                    Spacer(minLength: 8)
                    // Match GrowthCurve's exact controlSize and styling for visual consistency.
                    NativeSegmentedControl(options: Granularity.allCases, selection: $granularity) { $0.rawValue }
                        .fixedSize()
                        .accessibilityLabel("统计粒度")
                }

                Group {
                    switch granularity {
                    case .daily:
                        dailyChart(visibleDaily)
                            .id("daily-\(pageOffset)")
                            .transition(reduceMotion ? .identity : .opacity)
                    case .weekly:
                        weeklyChart(visibleWeekly)
                            .id("weekly")
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .frame(height: 204)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: granularity)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: pageOffset)

                HStack(spacing: 14) {
                    legendDot(color: .teal, label: "AC 过题")
                    legendDot(color: Color.teal.opacity(0.28), label: "其他提交（含重复 AC）")
                    Spacer(minLength: 0)
                    if granularity == .daily && totalDailyPages > 1 {
                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button("更早", systemImage: "chevron.left") {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                        pageOffset = min(totalDailyPages - 1, pageOffset + 1)
                                        hoveredID = nil
                                    }
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.glass)
                                .buttonBorderShape(.circle)
                                .controlSize(.mini)
                                .disabled(pageOffset >= totalDailyPages - 1)
                                .help("查看更早记录")

                                Text("\(totalDailyPages - pageOffset)/\(totalDailyPages)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(minWidth: 28)

                                Button("较新", systemImage: "chevron.right") {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                        pageOffset = max(0, pageOffset - 1)
                                        hoveredID = nil
                                    }
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.glass)
                                .buttonBorderShape(.circle)
                                .controlSize(.mini)
                                .disabled(pageOffset <= 0)
                                .help("查看较新记录")
                            }
                        }
                    }
                }
            }
            .onChange(of: granularity) { hoveredID = nil }
        } else {
            Text("近一年暂无提交").foregroundStyle(.secondary)
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func dailyChart(_ slice: [GrowthOverview.DailyBucket]) -> some View {
        let tickIDs = strideTicks(count: slice.count, desired: 6).map { slice[$0].dateString }
        return Chart {
            ForEach(slice) { item in
                let active = hoveredID == nil || hoveredID == item.id
                BarMark(
                    x: .value("日期", item.dateString),
                    y: .value("提交", item.uniqueAC),
                    width: .ratio(0.56),
                    stacking: .standard
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.teal, Color.cyan.opacity(0.85)],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )
                .cornerRadius(4)
                .opacity(active ? 1 : 0.35)
                .accessibilityLabel(item.dateString)

                if item.other > 0 {
                    BarMark(
                        x: .value("日期", item.dateString),
                        y: .value("提交", item.other),
                        width: .ratio(0.56),
                        stacking: .standard
                    )
                    .foregroundStyle(Color.teal.opacity(0.32))
                    .cornerRadius(4)
                    .opacity(active ? 1 : 0.35)
                    .accessibilityLabel(item.dateString)
                }
            }
            if let hoveredID, slice.contains(where: { $0.id == hoveredID }) {
                RuleMark(x: .value("选中", hoveredID))
                    .foregroundStyle(Color.teal.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .zIndex(-1)
            }
        }
        .chartLegend(.hidden)
        .chartXAxis {
            let tickSet = Set(tickIDs)
            AxisMarks { tick in
                if let dateStr = tick.as(String.self), tickSet.contains(dateStr) {
                    AxisValueLabel {
                        Text(String(dateStr.suffix(5)))
                            .font(.caption2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(minimumStride: 1, desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel().font(.caption2)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let point) = phase,
                          let plot = proxy.plotFrame,
                          geo[plot].contains(point),
                          let dateStr = proxy.value(atX: point.x - geo[plot].minX, as: String.self) else {
                        hoveredID = nil
                        return
                    }
                    hoveredID = dateStr
                }
            }
        }
    }

    private func weeklyChart(_ slice: [GrowthOverview.WeeklyBucket]) -> some View {
        let tickIDs = strideTicks(count: slice.count, desired: 6).map { slice[$0].id }
        return Chart {
            ForEach(slice) { item in
                let active = hoveredID == nil || hoveredID == item.id
                BarMark(
                    x: .value("周", item.id),
                    y: .value("提交", item.uniqueAC),
                    width: .ratio(0.58),
                    stacking: .standard
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.teal, Color.cyan.opacity(0.85)],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )
                .cornerRadius(4)
                .opacity(active ? 1 : 0.35)
                .accessibilityLabel(item.label)

                if item.other > 0 {
                    BarMark(
                        x: .value("周", item.id),
                        y: .value("提交", item.other),
                        width: .ratio(0.58),
                        stacking: .standard
                    )
                    .foregroundStyle(Color.teal.opacity(0.32))
                    .cornerRadius(4)
                    .opacity(active ? 1 : 0.35)
                    .accessibilityLabel(item.label)
                }
            }
            if let hoveredID, slice.contains(where: { $0.id == hoveredID }) {
                RuleMark(x: .value("选中", hoveredID))
                    .foregroundStyle(Color.teal.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .zIndex(-1)
            }
        }
        .chartLegend(.hidden)
        .chartXAxis {
            let tickSet = Set(tickIDs)
            AxisMarks { tick in
                if let idStr = tick.as(String.self), tickSet.contains(idStr) {
                    AxisValueLabel {
                        Text(String(idStr.suffix(5)))
                            .font(.caption2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(minimumStride: 1, desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel().font(.caption2)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let point) = phase,
                          let plot = proxy.plotFrame,
                          geo[plot].contains(point),
                          let idStr = proxy.value(atX: point.x - geo[plot].minX, as: String.self) else {
                        hoveredID = nil
                        return
                    }
                    hoveredID = idStr
                }
            }
        }
    }

    private func strideTicks(count: Int, desired: Int) -> [Int] {
        guard count > 0 else { return [] }
        let step = max(1, (count + desired - 1) / desired)
        return Array(stride(from: 0, to: count, by: step))
    }
}
