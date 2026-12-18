import SwiftUI

private struct RecordNotes: Decodable {
    let items: [RecordNote]
    let total: Int
}

private struct RecordResult: Decodable { let mistake: RecordNote }

private struct RecordPayload: Encodable {
    let platform, problem_id, problem_title, problem_url, key_point, notes, difficulty: String
    let tags: [String]
    init(_ note: RecordDraft) {
        platform = note.platform
        problem_id = note.problem_id.trimmingCharacters(in: .whitespacesAndNewlines)
        problem_title = note.problem_title
        problem_url = note.problem_url
        key_point = note.key_point
        notes = note.notes
        difficulty = note.difficulty
        tags = note.tags
    }
}

private enum RecordAction {
    case delete, review, master(Bool), lookup(MistakeSeed)
}

struct MistakesView: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items = [RecordNote]()
    @State private var total = 0
    @State private var loading = false
    @State private var updated: Date?
    @State private var failure: String?
    private var selected: RecordNote? { session.mistakeEditor.selected }
    private var note: RecordDraft { session.mistakeEditor.note }
    private var editing: Bool { session.mistakeEditor.editing }
    @State private var preview = false
    @State private var details = false
    @State private var working = false
    private var busy: Bool { working || session.savingMistake }
    @State private var success = false
    @State private var notice: String?
    @State private var discard = false
    @State private var deleting = false
    @State private var next: (() -> Void)?
    @State private var job: Task<Void, Never>?

    private var request: [String: String] {
        [
            "page": String(session.filters.mistakePage),
            "status": session.filters.mistakeStatus,
            "search": session.filters.mistakeSearch,
            "revision": String(session.revision)
        ]
    }

    var body: some View {
        VStack(spacing: BoardMetrics.sectionSpacing) {
            HStack {
                Image(systemName: "book.closed").foregroundStyle(.secondary)
                Text("\(total) 题").foregroundStyle(.secondary)
                Spacer()
                Button("新增错题", systemImage: "plus") {
                    transition { open(nil, draft: RecordDraft()) }
                }.buttonStyle(.glass).disabled(busy)
            }
            HSplitView {
                sidebar.frame(minWidth: 244, idealWidth: 276, maxWidth: 360)
                    .padding(BoardMetrics.barPadding).boardSurface().padding(.trailing, BoardMetrics.tightSpacing)
                VStack(alignment: .leading, spacing: BoardMetrics.itemSpacing) {
                    if session.savingMistake {
                        Label("正在保存…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                    } else if let error = session.mistakeEditor.saveError {
                        Label(error, systemImage: "exclamationmark.triangle").textSelection(.enabled)
                    } else if let notice {
                        Label(notice, systemImage: success ? "checkmark.circle.fill" : "info.circle")
                            .foregroundStyle(success ? Color.green : .secondary).textSelection(.enabled)
                    } else if session.mistakeEditor.saved && !working {
                        Label("已保存", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    if editing {
                        editor
                            .transition(reduceMotion ? .identity : .opacity)
                    } else {
                        ContentUnavailableView("选择一道题", systemImage: "book.closed", description: Text("从左侧查看笔记，或新增一道错题。"))
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }.frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity).padding(BoardMetrics.cardPadding).boardSurface().padding(.leading, BoardMetrics.tightSpacing)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: editing)
            }
            RecordStatus(loading: loading || busy, failure: failure, timestamp: updated) { session.refresh() }
        }.padding(BoardMetrics.pagePadding)
        .task(id: request) { [revision = session.revision] in
            await load()
            if !Task.isCancelled { session.report(.mistakes, failed: failure != nil, revision: revision) }
        }
        .onChange(of: session.filters.mistakeSearch) { session.filters.mistakePage = 1 }
        .onChange(of: session.filters.mistakeStatus) { session.filters.mistakePage = 1 }
        .onChange(of: session.dueOnly, initial: true) {
            if session.dueOnly {
                session.filters.mistakeStatus = "due"
                session.filters.mistakeSearch = ""
                session.filters.mistakePage = 1
                session.dueOnly = false
            }
        }
        .onAppear {
            if session.dirty && !session.savingMistake && session.mistakeEditor.saveError == nil {
                success = false
                notice = "已恢复未保存的草稿，请核对后保存。"
            }
            preview = !session.dirty && !note.notes.isEmpty
            consumeSeed()
        }
        .onChange(of: session.mistakeSeed) { consumeSeed() }
        .onDisappear { job?.cancel() }
        .onChange(of: session.savingMistake) { if !session.savingMistake { consumeSeed() } }
        .onChange(of: session.mistakeEditor.saved) {
            if session.mistakeEditor.saved { preview = !note.notes.isEmpty }
        }
        .alert("放弃未保存的修改？", isPresented: $discard) {
            Button("继续编辑", role: .cancel) { next = nil }
            Button("放弃修改", role: .destructive) {
                let proceed = next; next = nil
                open(selected)
                proceed?()
            }
        }
        .alert("从错题本删除这道题？", isPresented: $deleting) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { perform(.delete) }
        } message: { Text("笔记、未保存的修改和复习进度都会丢失。") }
    }

    private var sidebar: some View {
        @Bindable var state = session.filters
        return VStack(spacing: 10) {
            TextField("搜索题号、题名或笔记", text: $state.mistakeSearch)
                .boardField(shape: .capsule)
            NativeSegmentedControl(options: ["all", "due", "pending_review", "mastered"],
                                   selection: $state.mistakeStatus,
                                   distribution: .fillProportionally) { status in
                switch status {
                case "due": "到期"
                case "pending_review": "待复习"
                case "mastered": "已掌握"
                default: "全部"
                }
            }
            .accessibilityLabel("复习状态")
            List(selection: Binding<Int?>(get: { note.id }, set: { id in
                guard let item = items.first(where: { $0.id == id }), id != note.id else { return }
                guard !busy else { return }
                transition { open(item) }
            })) {
                ForEach(items) { item in
                    MistakeListRow(item: item)
                        .tag(item.id)
                        .listRowBackground(Color.clear)
                }
            }.listStyle(.plain).scrollContentBackground(.hidden).disabled(busy)
                .id(state.mistakePage)
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: items.map(\.id))
                .overlay { if items.isEmpty && !loading && failure == nil { Text("暂无匹配的错题").foregroundStyle(.secondary) } }
            RecordPaging(page: $state.mistakePage, total: total)
        }
    }

    private var binding: Binding<RecordDraft> {
        Binding(get: { note }, set: { value in
            session.mistakeEditor.edit(value)
            notice = nil
        })
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if note.id == nil {
                    RecordPlatform(selection: binding.platform, all: false)
                    TextField("题号", text: binding.problem_id).boardField().frame(maxWidth: 145)
                } else {
                    Text("\(RecordSite.names[note.platform] ?? note.platform) · \(note.problem_id)").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        if let url = RecordSite.web(note.problem_url) ?? RecordSite.link(note.platform, note.problem_id) {
                            Button("原题", systemImage: "arrow.up.right.square") { openURL(url) }
                                .buttonStyle(.glass)
                        }
                        if note.id != nil {
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = true }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.glass)
                                .buttonBorderShape(.circle)
                        }
                    }
                }
            }
            TextField("题名", text: binding.problem_title).font(.title2.bold()).boardField()
            TextField("一句话记录解题关键或易错点", text: binding.key_point).boardField()
            DisclosureGroup("标签、难度与原题链接", isExpanded: $details) {
                HStack {
                    TextField("标签，用逗号分隔", text: binding.tagText).boardField()
                    TextField("难度", text: binding.difficulty).boardField().frame(maxWidth: 100)
                }
                TextField("原题链接", text: binding.problem_url).boardField()
            }
            if let selected {
                HStack {
                    Text("复习 \(selected.review_count) 次").foregroundStyle(.secondary)
                    if !selected.mastered { Text(selected.next_review_at ?? "").foregroundStyle(.secondary).help("下次复习日期") }
                    Spacer()
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if !selected.mastered {
                                Button("复习打卡") { perform(.review) }.buttonStyle(.glass)
                            }
                            Button(selected.mastered ? "重新学习" : "标为掌握") { perform(.master(!selected.mastered)) }
                                .buttonStyle(.glass)
                        }
                    }
                }.disabled(session.dirty).controlSize(.small)
            }
            Divider()
            HStack {
                NativeSegmentedControl(options: [false, true], selection: $preview) { $0 ? "预览" : "编辑" }
                    .frame(width: 128)
                    .accessibilityLabel("笔记模式")
                Spacer()
                if session.dirty { Text("未保存").foregroundStyle(.secondary) }
                Button("取消") { transition { open(selected) } }
                    .buttonStyle(.glass)
                    .disabled(!session.dirty && note.id != nil)
                Button("保存", systemImage: "checkmark") { save() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(session.page != .mistakes || (!session.dirty && note.id != nil) || note.problem_id.trimmingCharacters(in: .whitespaces).isEmpty || note.problem_title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ZStack {
                if preview {
                    if note.notes.isEmpty { ContentUnavailableView("还没有笔记", systemImage: "note.text") }
                    else { RecordPreview(source: note.notes) }
                } else {
                    TextEditor(text: binding.notes)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .accessibilityLabel("Markdown 笔记")
                        .id(note.id)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: preview)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    Color(nsColor: .textBackgroundColor).opacity(preview ? 0.25 : 0.6),
                    in: ConcentricRectangle(corners: .concentric(minimum: .fixed(12)), isUniform: true)
                )
                .overlay {
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(12)), isUniform: true)
                        .stroke(.primary.opacity(0.1), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            Text("Markdown  ·  用 ```cpp 等围栏插入代码  ·  ⌘S 保存").font(.caption).foregroundStyle(.secondary)
        }.disabled(busy)
    }

    private func transition(_ action: @escaping () -> Void) {
        if session.dirty { next = action; discard = true } else { action() }
    }

    private func open(_ item: RecordNote?, draft: RecordDraft? = nil) {
        session.mistakeEditor.open(item, draft: draft)
        preview = item != nil && !note.notes.isEmpty
        details = false
        notice = nil
    }

    private func consumeSeed() {
        guard session.page == .mistakes, !busy, let seed = session.mistakeSeed else { return }
        session.mistakeSeed = nil
        transition { perform(.lookup(seed)) }
    }

    private func load() async {
        var params = request
        params["revision"] = nil
        params["page_size"] = "50"
        loading = true
        failure = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            if !session.filters.mistakeSearch.isEmpty { try await Task.sleep(for: .milliseconds(240)) }
            let data: RecordNotes = try await session.api.get("/api/mistakes", query: params)
            try Task.checkCancellation()
            if session.filters.mistakePage > 1 && data.items.isEmpty {
                session.filters.mistakePage = max(1, (data.total + 49) / 50)
                return
            }
            items = data.items; total = data.total; updated = .now
            if !busy, let match = items.first(where: { $0.id == note.id }) {
                session.mistakeEditor.refresh(match)
            }
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func save() {
        guard !busy, let token = session.mistakeEditor.beginSave() else { return }
        notice = nil
        // Unlike page-local jobs, this request must survive navigation.
        Task { [session, api = session.api, current = note] in
            guard session.mistakeEditor.isPending(token) else { return }
            do {
                let base = "/api/mistakes"
                let created: RecordNote?
                if let id = current.id {
                    let _: Ack = try await api.send("\(base)/\(id)", method: "PUT", body: RecordPayload(current))
                    created = nil
                } else {
                    let keys: RecordKeys = try await api.get(base + "/keys")
                    guard session.mistakeEditor.isPending(token) else { return }
                    guard !keys.keys.contains(current.key) else {
                        session.mistakeEditor.fail(token, message: "这道题已收录。请先复制草稿内容，再从列表打开已有笔记。")
                        return
                    }
                    let response: RecordResult = try await api.send(base, body: RecordPayload(current))
                    created = response.mistake
                }
                if session.mistakeEditor.finish(token, created: created) {
                    if session.page != .mistakes { session.mistakeEditor.leavePage() }
                    session.refresh()
                }
            } catch {
                session.mistakeEditor.fail(token, message: error.localizedDescription)
            }
        }
    }

    private func perform(_ action: RecordAction) {
        guard !busy else { return }
        working = true
        success = false
        notice = nil
        let api = session.api
        let current = note
        job = Task {
            defer {
                working = false
                if !Task.isCancelled { consumeSeed() }
            }
            do {
                let base = "/api/mistakes"
                let path = base + "/" + String(current.id ?? 0)
                switch action {
                case .lookup(let seed):
                    var number = 1
                    while true {
                        let data: RecordNotes = try await api.get(base, query: ["platform": seed.platform, "search": seed.problemID, "page": String(number), "page_size": "50"])
                        try Task.checkCancellation()
                        if let match = data.items.first(where: { $0.platform == seed.platform && $0.problem_id == seed.problemID }) {
                            open(match); return
                        }
                        if data.items.isEmpty || number * 50 >= data.total { break }
                        number += 1
                    }
                    open(nil, draft: RecordDraft(platform: seed.platform, problem_id: seed.problemID, problem_title: seed.title, problem_url: seed.url))
                    return
                case .delete:
                    let _: Ack = try await api.send(path, method: "DELETE", body: [String: String]())
                    try Task.checkCancellation()
                    open(nil)
                    success = true; notice = "已删除错题"
                case .review, .master:
                    let result: RecordResult
                    if case .master(let value) = action {
                        result = try await api.send(path + "/toggle-master", body: ["mastered": value])
                    } else {
                        result = try await api.send(path + "/review", body: [String: String]())
                    }
                    try Task.checkCancellation()
                    open(result.mistake)
                    success = true
                    if case .master(let mastered) = action { notice = mastered ? "已标为掌握" : "已恢复学习" }
                    else { notice = "复习打卡成功" }
                }
                session.refresh()
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}

private struct MistakeListRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let item: RecordNote

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.problem_title).font(.headline).lineLimit(2)
            Text("\(RecordSite.names[item.platform] ?? item.platform) · \(item.problem_id)")
                .foregroundStyle(.secondary).lineLimit(1)
            if item.mastered { Label("已掌握", systemImage: "checkmark.seal").foregroundStyle(.green) }
            else if item.is_due == true { Label("已到期", systemImage: "clock").foregroundStyle(.orange) }
            else { Text("待复习  \(item.next_review_at ?? "")").foregroundStyle(.secondary) }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(Color.accentColor.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
    }
}
