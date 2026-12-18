import SwiftUI

private struct AccountList: Decodable, Sendable {
    let accounts: [AccountRow]
}

private struct AccountRow: Identifiable, Decodable, Sendable {
    let id: Int
    let platform, handle: String
    let alias, status, status_message, last_synced_at: String?
    let is_primary: Int

    var name: String { AccountInput.cleaned(alias ?? "") ?? handle }
    var site: String { AccountSite(rawValue: platform)?.name ?? platform }
}

private enum AccountSite: String, CaseIterable {
    case codeforces, atcoder, luogu, acwing

    var name: String {
        switch self {
        case .codeforces: "Codeforces"
        case .atcoder: "AtCoder"
        case .luogu: "洛谷"
        case .acwing: "AcWing"
        }
    }
}

private struct AccountSync: Decodable, Sendable {
    let success: Bool
    let count: Int
    let message: String?
}

private enum AccountSheet: Identifiable {
    case password, add, edit(AccountRow)
    var id: String {
        switch self {
        case .password: "password"
        case .add: "add"
        case .edit(let row): "edit-\(row.id)"
        }
    }
}

private struct AppearanceSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var appearance = BoardAppearance.shared
    @State private var choosing = false
    @State private var loading = false
    @State private var errorText: String?
    private let palette = [0x007AFF, 0x6555CF, 0xAF52DE, 0xDC366F, 0xE97315, 0x238760, 0x008994]
    private let names = ["海蓝", "靛青", "紫罗兰", "玫红", "琥珀", "松绿", "青碧"]

    var body: some View {
        VStack(alignment: .leading, spacing: BoardMetrics.itemSpacing) {
            HStack {
                Label("外观", systemImage: "paintpalette").font(.headline)
                Spacer()
                NativeSegmentedControl(options: BoardMode.allCases, selection: $appearance.mode) { $0.rawValue }
                    .frame(width: 260)
                    .accessibilityLabel("显示模式")
            }
            Divider().opacity(0.55)
            HStack(spacing: BoardMetrics.tightSpacing) {
                Text("主题色")
                Spacer()
                if appearance.rgb < 0 {
                    Button("默认") { appearance.rgb = -1 }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("默认") { appearance.rgb = -1 }
                        .buttonStyle(.glass)
                }
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(palette.indices, id: \.self) { index in
                            let selected = appearance.rgb == palette[index]
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                    appearance.rgb = palette[index]
                                }
                            } label: {
                                Circle().fill(BoardAppearance.color(palette[index])).frame(width: 18, height: 18)
                                    .overlay { if selected { Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white) } }
                                    .scaleEffect(selected ? 1.12 : 1.0)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .help(names[index])
                            .accessibilityLabel(names[index])
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                ColorPicker("自定义", selection: $appearance.color, supportsOpacity: false)
                    .fixedSize()
            }
            Divider().opacity(0.55)
            HStack(spacing: BoardMetrics.itemSpacing) {
                BoardBackdropThumbnail().frame(width: 78, height: 48).clipShape(.rect(cornerRadius: BoardMetrics.badgeRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("背景图片")
                    Text(appearance.wallpaper == nil ? "默认 · 随外观变化" : "自定义 · 保存在此 Mac")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                if appearance.wallpaper != nil {
                    Button("恢复默认") {
                        do { try appearance.resetWallpaper(); errorText = nil }
                        catch { errorText = error.localizedDescription }
                    }
                    .buttonStyle(.glass)
                }
                Button("选择图片…", systemImage: "photo") { choosing = true }
                    .buttonStyle(.glass)
            }.disabled(loading)
            if let errorText { Text(errorText).foregroundStyle(.red) }
        }
        .padding(BoardMetrics.cardPadding).boardSurface()
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            loading = true
            errorText = nil
            Task { @MainActor in
                defer { loading = false }
                do { try await appearance.install(result.get()) }
                catch { errorText = "无法设置背景：\(error.localizedDescription)" }
            }
        }
    }
}

struct AccountSettingsView: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var accounts: [AccountRow] = []
    @State private var updated: Date?
    @State private var loadError: String?
    @State private var notice: String?
    @State private var failure: String?
    @State private var sheet: AccountSheet?
    @State private var removal: AccountRow?
    @State private var confirmLogout = false
    @State private var busy: Int?

    private var hasDraft: Bool { session.dirty || session.draft != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BoardMetrics.sectionSpacing) {
                VStack(alignment: .leading, spacing: BoardMetrics.itemSpacing) {
                    HStack(spacing: BoardMetrics.itemSpacing) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.username).font(.headline)
                            Text(session.server).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        GlassEffectContainer(spacing: 8) {
                            HStack(spacing: 8) {
                                Button("修改密码", systemImage: "key") { sheet = .password }
                                    .buttonStyle(.glass)
                                    .disabled(hasDraft || busy != nil)
                                Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                    confirmLogout = true
                                }
                                .buttonStyle(.glass)
                            }
                        }
                    }
                    if hasDraft {
                        Label("请先保存错题草稿，再修改密码。", systemImage: "square.and.pencil")
                            .foregroundStyle(.secondary)
                    }
                }.padding(BoardMetrics.cardPadding).boardSurface()
                AppearanceSettings()
                VStack(alignment: .leading, spacing: BoardMetrics.itemSpacing) {
                    HStack {
                        Label("平台账号", systemImage: "link").font(.headline)
                        Spacer()
                        if let updated {
                            Text("更新于 \(updated.formatted(date: .abbreviated, time: .standard))")
                                .foregroundStyle(.secondary).font(.callout)
                        } else if loadError == nil {
                            ProgressView().controlSize(.small)
                            Text("正在读取平台账号…")
                        }
                        Button("绑定账号", systemImage: "plus") { sheet = .add }
                            .buttonStyle(.glass).disabled(busy != nil)
                    }
                    if let loadError {
                        HStack {
                            Label(loadError, systemImage: "exclamationmark.triangle")
                            Spacer()
                            Button("重试", systemImage: "arrow.clockwise") { session.refresh() }
                                .buttonStyle(.glass)
                        }
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    } else if let notice {
                        Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    if accounts.isEmpty && updated != nil {
                        ContentUnavailableView("还没有绑定账号", systemImage: "link",
                            description: Text("绑定刷题平台账号后，即可同步提交记录。"))
                    }
                    ForEach(accounts) { row in
                        Divider().opacity(0.55)
                        account(row)
                    }
                    Text("每个平台的第一个账号会自动设为主账号。")
                        .font(.callout).foregroundStyle(.secondary)
                }.padding(BoardMetrics.cardPadding).boardSurface()
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: accounts.map(\.id))
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: notice)
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: failure)
                ReminderSettingsView()
            }.padding(BoardMetrics.pagePadding)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .task(id: session.revision) { [revision = session.revision] in
            await load()
            if !Task.isCancelled { session.report(.settings, failed: loadError != nil, revision: revision) }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .password: AccountEditor(password: true)
            case .add: AccountEditor() { saved() }
            case .edit(let row): AccountEditor(row: row) { saved() }
            }
        }
        .alert("退出 OIBoard？", isPresented: $confirmLogout) {
            Button("取消", role: .cancel) {}
            Button(hasDraft ? "放弃草稿并退出" : "退出登录", role: .destructive) { session.logout() }
        } message: {
            Text(hasDraft ? "未保存的错题草稿将丢失。" : "退出后可以切换账号或服务地址。")
        }
        .alert("解除绑定？", item: $removal) { row in
            Button("取消", role: .cancel) {}
            Button("解除绑定", role: .destructive) { perform(.remove, row) }
        } message: { row in
            Text("将停止同步 \(row.site) 的 \(row.name)，历史提交记录会保留。")
        }
    }

    private func account(_ row: AccountRow) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: BoardMetrics.tightSpacing) {
                    Text(row.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    if row.is_primary == 1 {
                        Label("主账号", systemImage: "star.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }
                Text(row.handle == row.name ? row.site : "\(row.site) · \(row.handle)")
                    .foregroundStyle(.secondary).textSelection(.enabled)
                if row.status == "error" {
                    Label(row.status_message ?? "同步失败", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red)
                } else if let date = row.last_synced_at, !date.isEmpty {
                    Text("上次同步 \(date)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("尚未同步").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if busy == row.id { ProgressView().controlSize(.small) }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if AccountSite(rawValue: row.platform) != nil {
                        Button("同步", systemImage: "arrow.triangle.2.circlepath") { perform(.sync, row) }
                            .buttonStyle(.glass)
                    }
                    Button("编辑", systemImage: "pencil") { sheet = .edit(row) }
                        .buttonStyle(.glass)
                    Menu {
                        if row.is_primary != 1 {
                            Button("设为主账号", systemImage: "star") { perform(.primary, row) }
                        }
                        Button("解除绑定…", systemImage: "link.badge.minus", role: .destructive) { removal = row }
                    } label: {
                        Label("更多操作", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .fixedSize()
                }
            }
        }
        .disabled(busy != nil)
        .padding(.vertical, 4)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: busy == row.id)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: row.is_primary)
    }

    private func load() async {
        do {
            let result: AccountList = try await session.api.get("/api/accounts")
            try Task.checkCancellation()
            accounts = result.accounts
            updated = .now
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = "无法更新账号：\(error.localizedDescription)" }
        }
    }

    private func saved() {
        failure = nil
        notice = "账号已保存"
        session.refresh()
    }

    private enum Action { case sync, primary, remove }

    private func perform(_ action: Action, _ row: AccountRow) {
        guard busy == nil else { return }
        busy = row.id
        failure = nil
        notice = nil
        let path = "/api/accounts/\(row.id)"
        let body: [String: String] = [:]
        let api = session.api
        Task {
            defer { busy = nil }
            do {
                switch action {
                case .sync:
                    let result: AccountSync = try await api.send(path + "/sync", body: body)
                    if result.success {
                        notice = "\(row.name) 同步完成，获取 \(result.count) 条提交。"
                    } else {
                        failure = result.message ?? "同步未完成，请重试。"
                    }
                case .primary:
                    let _: Ack = try await api.send(path + "/primary", body: body)
                    notice = "\(row.name) 已设为 \(row.site) 主账号。"
                case .remove:
                    let _: Ack = try await api.send(path, method: "DELETE", body: body)
                    accounts.removeAll { $0.id == row.id }
                    notice = "已解除绑定，历史提交记录已保留。"
                }
                session.refresh()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct AccountPassword: Encodable, Sendable {
    let old_password, new_password: String
}

private struct AccountEditor: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let password: Bool
    let row: AccountRow?
    let onSave: () -> Void
    @State private var site = AccountSite.codeforces
    @State private var handle: String
    @State private var alias: String
    @State private var primary = false
    @State private var current = ""
    @State private var replacement = ""
    @State private var confirmation = ""
    @State private var saving = false
    @State private var errorText: String?

    init(password: Bool = false, row: AccountRow? = nil, onSave: @escaping () -> Void = {}) {
        self.password = password
        self.row = row
        self.onSave = onSave
        _handle = State(initialValue: row?.handle ?? "")
        _alias = State(initialValue: row?.alias ?? "")
    }

    private var input: AccountInput? {
        AccountInput(platform: row == nil ? site.rawValue : nil, handle: handle, alias: alias,
                     is_primary: primary ? true : nil)
    }

    private var tooShort: Bool { replacement.unicodeScalars.count < 6 }
    private var mismatch: Bool { !replacement.utf8.elementsEqual(confirmation.utf8) }

    private var valid: Bool {
        if !password { return input != nil }
        return !current.isEmpty && !tooShort && !mismatch && !session.dirty && session.draft == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(password ? "修改密码" : (row == nil ? "绑定平台账号" : "编辑平台账号")).font(.title2.bold())
            Form {
                if password {
                    SecureField("当前密码", text: $current).textContentType(.password).boardField()
                    SecureField("新密码", text: $replacement, prompt: Text("至少 6 个字符")).textContentType(.newPassword)
                        .boardField(invalid: !replacement.isEmpty && tooShort)
                    SecureField("确认新密码", text: $confirmation).textContentType(.newPassword)
                        .boardField(invalid: !confirmation.isEmpty && mismatch)
                } else {
                    if let row {
                        LabeledContent("平台", value: row.site)
                    } else {
                        LabeledContent("平台") {
                            NativeGlassPopUp(title: "平台", options: AccountSite.allCases, selection: $site) { $0.name }
                                .fixedSize()
                        }
                    }
                    TextField("用户名或 UID", text: $handle).autocorrectionDisabled()
                        .boardField(invalid: !handle.isEmpty && input == nil)
                    TextField("备注名", text: $alias, prompt: Text("选填")).boardField()
                    if row?.is_primary != 1 { Toggle("设为该平台的主账号", isOn: $primary).toggleStyle(.checkbox) }
                }
            }
            .formStyle(.columns).disabled(saving)
            if password {
                Text("修改后所有设备都会退出登录，请使用新密码重新登录。")
                    .font(.callout).foregroundStyle(.secondary)
                if !replacement.isEmpty && tooShort {
                    Text("新密码至少需要 6 个字符。").foregroundStyle(.red)
                } else if !confirmation.isEmpty && mismatch {
                    Text("两次输入的新密码不一致。").foregroundStyle(.red)
                }
            } else if !handle.isEmpty && input == nil {
                Text("用户名或 UID 不能只包含空格。").foregroundStyle(.red)
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .lineLimit(4).textSelection(.enabled)
            }
            HStack {
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("取消", role: .cancel) { dismiss() }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button(password ? "修改并退出" : "保存") { saving = true }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }
            .disabled(saving)
        }
        .frame(width: 420).padding(24)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: saving)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: errorText)
        .interactiveDismissDisabled(saving)
        .task(id: saving) { if saving { await save() } }
    }

    private func save() async {
        defer { saving = false }
        errorText = nil
        do {
            if password {
                let body = AccountPassword(old_password: current, new_password: replacement)
                let _: Ack = try await session.api.send("/api/auth/password", body: body)
                try Task.checkCancellation()
                current = ""
                replacement = ""
                confirmation = ""
                dismiss()
                session.logout()
            } else if let input {
                let path = row.map { "/api/accounts/\($0.id)" } ?? "/api/accounts"
                let _: Ack = try await session.api.send(path, method: row == nil ? "POST" : "PUT", body: input)
                try Task.checkCancellation()
                dismiss()
                onSave()
            }
        } catch {
            if !Task.isCancelled { errorText = error.localizedDescription }
        }
    }
}
