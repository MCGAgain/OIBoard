import SwiftUI

private struct RecordSubmission: Decodable, Identifiable {
    let id, platform, problem_id, problem_title, submitted_at, verdict: String
    let code_language, submission_url: String?
    var link: URL? { RecordSite.link(platform, problem_id) ?? RecordSite.web(submission_url ?? "") }
}

private struct RecordSubmissions: Decodable {
    let submissions: [RecordSubmission]
    let total: Int
}

struct RecordKeys: Decodable { let keys: Set<String> }

struct SubmissionsView: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var response: RecordSubmissions?
    @State private var loaded: RecordQuery?
    @State private var keys: Set<String>?
    @State private var loading = false
    @State private var failure: String?
    @State private var keysFailed = false
    @State private var updated: Date?
    @State private var calendarOpen = false
    @State private var picked = Date.now

    private var incoming: String? { session.submissionFilter.map { $0.date + ":" + $0.platform } }
    private var query: RecordQuery {
        RecordQuery(
            platform: session.filters.submissionPlatform,
            date: session.filters.submissionDate,
            verdict: session.filters.submissionVerdict,
            search: session.filters.submissionSearch,
            page: session.filters.submissionPage
        )
    }
    private var filters: RecordQuery { var q = query; q.page = 1; return q }
    private var request: [String: String] { query.parameters.merging(["revision": String(session.revision)]) { _, b in b } }

    var body: some View {
        @Bindable var state = session.filters
        VStack(alignment: .leading, spacing: BoardMetrics.sectionSpacing) {
            HStack {
                Image(systemName: "list.bullet.rectangle").foregroundStyle(.secondary)
                if let response { Text("共 \(response.total) 条").foregroundStyle(.secondary) }
                Spacer()
                RecordPaging(page: $state.submissionPage, total: response?.total ?? 0).disabled(loaded != query)
            }
            HStack {
                RecordPlatform(selection: $state.submissionPlatform)
                NativeGlassPopUp(title: "结果", options: ["all", "AC", "WA"], selection: $state.submissionVerdict) {
                    ["all": "全部结果", "AC": "通过", "WA": "未通过"][$0] ?? $0
                }
                .fixedSize()
                Button(state.submissionDate.isEmpty ? "全部日期" : state.submissionDate, systemImage: "calendar") {
                    calendarOpen = true
                }
                .buttonStyle(.glass)
                .popover(isPresented: $calendarOpen) { datePicker }
                TextField("题名、题号或语言", text: $state.submissionSearch)
                    .boardField(shape: .capsule)
                Button("清除筛选", systemImage: "arrow.counterclockwise") {
                    state.submissionPlatform = "all"
                    state.submissionVerdict = "all"
                    state.submissionDate = ""
                    state.submissionSearch = ""
                    state.submissionPage = 1
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("清除筛选")
                .disabled(filters == RecordQuery())
            }.padding(BoardMetrics.barPadding).boardSurface()
            List(response?.submissions ?? []) { item in
                SubmissionRow(
                    item: item,
                    saved: keys?.contains(item.platform + ":" + item.problem_id) == true,
                    keysLoaded: keys != nil,
                    onOpenURL: { openURL($0) },
                    onOpenMistake: {
                        session.showMistake(platform: item.platform, problemID: item.problem_id,
                                            title: item.problem_title, url: item.link?.absoluteString ?? "")
                    }
                )
                .listRowBackground(Color.clear)
            }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .overlay {
                    if response?.submissions.isEmpty != false {
                        if loading { ProgressView("正在读取提交…") }
                        else if failure == nil { ContentUnavailableView("暂无匹配的提交", systemImage: "tray") }
                    }
                }
                .padding(BoardMetrics.barPadding).boardSurface()
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: response?.submissions.map(\.id))
            if loaded != nil && loaded != query { Text("当前显示上一次查询的结果").foregroundStyle(.secondary) }
            RecordStatus(loading: loading, failure: failure ?? (keysFailed ? "错题收录状态未更新" : nil),
                         timestamp: updated) { session.refresh() }
        }
        .padding(BoardMetrics.pagePadding)
        .onChange(of: incoming, initial: true) {
            guard let filter = session.submissionFilter else { return }
            let site = filter.platform == "leetcode_cn" ? "leetcode" : filter.platform
            session.filters.submissionPlatform = site.isEmpty ? "all" : site
            session.filters.submissionDate = filter.date
            session.filters.submissionVerdict = "all"
            session.filters.submissionSearch = ""
            session.filters.submissionPage = 1
            session.submissionFilter = nil
        }
        .onChange(of: filters) { session.filters.submissionPage = 1 }
        .task(id: request) { [revision = session.revision] in
            await load()
            if !Task.isCancelled { session.report(.submissions, failed: failure != nil, revision: revision) }
        }
        .task(id: session.revision) { [revision = session.revision] in
            do {
                let data: RecordKeys = try await session.api.get("/api/mistakes/keys")
                try Task.checkCancellation()
                keys = data.keys
                keysFailed = false
            } catch { if !Task.isCancelled { keysFailed = true } }
            if !Task.isCancelled { session.report(.keys, failed: keysFailed, revision: revision) }
        }
    }

    private var datePicker: some View {
        VStack {
            DatePicker("提交日期", selection: $picked, displayedComponents: .date).datePickerStyle(.graphical)
            HStack {
                Button("全部日期") { session.filters.submissionDate = ""; calendarOpen = false }
                    .buttonStyle(.glass)
                Spacer()
                Button("应用日期") {
                    let format = DateFormatter()
                    format.locale = Locale(identifier: "en_US_POSIX")
                    format.dateFormat = "yyyy-MM-dd"
                    session.filters.submissionDate = format.string(from: picked)
                    calendarOpen = false
                }.buttonStyle(.glassProminent)
            }
        }.padding().frame(width: 310)
    }

    private func load() async {
        let target = query
        loading = true
        failure = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            if !target.search.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            let page: RecordSubmissions = try await session.api.get("/api/stats/submissions", query: target.parameters)
            try Task.checkCancellation()
            guard query == target else { return }
            if target.page > 1 && page.submissions.isEmpty {
                session.filters.submissionPage = max(1, (page.total + 49) / 50)
                return
            }
            response = page
            loaded = target
            updated = .now
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}

private struct SubmissionRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let item: RecordSubmission
    let saved: Bool
    let keysLoaded: Bool
    let onOpenURL: (URL) -> Void
    let onOpenMistake: () -> Void

    var body: some View {
        let passed = item.verdict == "AC"
        HStack(spacing: 14) {
            Text(item.verdict).font(.system(.callout, design: .monospaced).bold())
                .foregroundStyle(passed ? Color.green : .orange).frame(minWidth: 44)
                .padding(6).background((passed ? Color.green : .orange).opacity(0.1), in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.problem_title.isEmpty ? item.problem_id : item.problem_title).font(.headline).lineLimit(2)
                Text([RecordSite.names[item.platform] ?? item.platform, item.problem_id, item.code_language ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: "  ·  ")).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(item.submitted_at.replacingOccurrences(of: "T", with: " ")).monospacedDigit().foregroundStyle(.secondary)
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let url = item.link {
                        Button("打开原题", systemImage: "arrow.up.right") { onOpenURL(url) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .help("打开原题")
                    }
                    Button(saved ? "查看笔记" : (keysLoaded ? "加入错题" : "错题本"), systemImage: saved ? "book" : "plus", action: onOpenMistake)
                        .buttonStyle(.glass)
                }
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(Color.accentColor.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .controlSize(.small)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: saved)
    }
}
