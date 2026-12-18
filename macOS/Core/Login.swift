import SwiftUI

private struct Challenge: Decodable, Sendable {
    let captcha_id, captcha_image: String
    var image: NSImage? {
        guard let encoded = captcha_image.split(separator: ",").last,
              let bytes = Data(base64Encoded: String(encoded)) else { return nil }
        return NSImage(data: bytes)
    }
}

struct LoginView: View {
    @Environment(Session.self) private var session
    @State private var address = ""
    @State private var invalidAddress = false
    @State private var user = ""
    @State private var password = ""
    @State private var code = ""
    @State private var register = false
    @State private var busy = false
    @State private var captcha: Challenge?
    @State private var discard = false
    @State private var pending: Task<Void, Never>?
    @FocusState private var focus: Field?
    private enum Field { case server, username, password, code }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var remember = false
    @State private var saved = false
    @State private var visible = false
    @State private var refreshing = false

    private var motion: Animation? { reduced ? nil : .smooth(duration: 0.24) }
    private var ready: Bool {
        !address.isEmpty && (captcha == nil || (!user.isEmpty && !password.isEmpty && !code.isEmpty))
    }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 16) {
            Label(register ? "创建账号" : "登录 OIBoard", systemImage: "chart.xyaxis.line")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .contentTransition(.opacity)
            VStack(alignment: .leading, spacing: 8) {
                Text("服务器地址").font(.headline)
                TextField("https://", text: Binding(get: { address }, set: { value in
                    guard value != address else { return }
                    address = value
                    invalidAddress = false
                    captcha = nil
                    code = ""
                    user = ""
                    resetPassword()
                    session.canRetryRestore = false
                    session.message = ""
                })).focused($focus, equals: .server).boardField(invalid: invalidAddress)
            }
            if captcha != nil {
                credentials.transition(reduced ? .opacity : .opacity.combined(with: .offset(y: -6)))
            }
            HStack {
                if captcha != nil {
                    Toggle("记住密码", isOn: Binding(get: { remember }, set: { enabled in
                        if !enabled && saved { forget() } else { remember = enabled }
                    })).help("仅在登录成功后保存到此 Mac 的钥匙串，取消勾选将删除已存密码。")
                    if saved { Button("忘记密码", action: forget).buttonStyle(.glass) }
                    Spacer()
                }
                Toggle("自动登录", isOn: $session.autoLogin)
                    .help("下次启动时使用已有会话登录，无需保存密码。")
            }.toggleStyle(.checkbox).controlSize(.small)
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.secondary).font(.callout)
                    .fixedSize(horizontal: false, vertical: true).lineLimit(3)
            }
            if session.canRetryRestore {
                Button("重试自动登录") { session.retryRestore() }.buttonStyle(.glassProminent)
            }
            Button {
                guard !busy, ready else { return }
                pending = Task { await submit() }
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(actionTitle).fontWeight(.semibold)
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(!ready)
            if session.draft != nil {
                Button("放弃暂存的笔记", role: .destructive) { discard = true }.buttonStyle(.glass)
            } else if captcha != nil {
                Button(register ? "已有账号？返回登录" : "创建账号") {
                    register.toggle()
                    resetPassword()
                    user = ""
                    code = ""
                    session.message = ""
                    focus = .username
                }.buttonStyle(.glass).controlSize(.regular)
            }
        }
        .controlSize(.large).disabled(busy)
        .frame(width: 344).padding(28).boardSurface(radius: BoardMetrics.modalRadius)
        .animation(motion, value: captcha != nil)
        .animation(motion, value: register)
        .animation(motion, value: session.message)
        .opacity(visible ? 1 : 0).offset(y: visible || reduced ? 0 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            withAnimation(motion) { visible = true }
            address = session.server
            focus = .server
            if !address.isEmpty && !session.canRetryRestore { await loadCode(keepMessage: true) }
        }
        .onDisappear { pending?.cancel(); resetPassword() }
        .confirmationDialog("放弃未保存的笔记？", isPresented: $discard) {
            Button("放弃笔记", role: .destructive) { session.mistakeEditor = MistakeEditor(); session.message = "" }
        }
    }

    private var actionTitle: String {
        if refreshing { return "正在获取验证码…" }
        if busy { return register ? "正在注册…" : "正在登录…" }
        if session.canRetryRestore { return "手动登录" }
        if captcha == nil { return "连接服务器" }
        return register ? "注册并登录" : "登录"
    }

    private var credentials: some View {
        VStack(spacing: 12) {
            TextField("用户名", text: Binding(get: { user }, set: { value in
                guard value != user else { return }
                user = value
                resetPassword()
            })).focused($focus, equals: .username).boardField()
            SecureField("密码", text: $password).focused($focus, equals: .password).boardField()
            HStack {
                TextField("验证码", text: $code).focused($focus, equals: .code).boardField()
                if let image = captcha?.image {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 108, height: 38)
                        .clipShape(.rect(cornerRadius: 8)).accessibilityLabel("图形验证码")
                }
                Button("换一张", systemImage: "arrow.clockwise") {
                    pending = Task { await loadCode() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("更换验证码")
            }
        }
        .onChange(of: focus) { previous, next in
            if previous == .username && (next == .password || next == .code) { fillPassword() }
        }
    }

    private func resetPassword() {
        password = ""
        saved = false
        remember = false
    }

    private func fillPassword() {
        guard !register, !user.isEmpty, password.isEmpty, let server = API.normalized(address) else { return }
        do {
            if let value = try Vault.password(for: server, username: user) {
                password = value
                saved = true
                remember = true
            }
        } catch { session.message = error.localizedDescription }
    }

    private func forget() {
        guard let server = API.normalized(address) else { return }
        do {
            try Vault.forget(server, username: user)
            resetPassword()
            focus = .password
        } catch { session.message = error.localizedDescription }
    }

    private func loadCode(keepMessage: Bool = false) async {
        guard let server = API.normalized(address) else {
            invalidAddress = true
            session.message = ServiceError.invalidAddress.localizedDescription
            focus = .server
            return
        }
        busy = true
        refreshing = true
        session.canRetryRestore = false
        defer { busy = false; refreshing = false }
        code = ""
        if !keepMessage { session.message = "" }
        let service = API(server: server)
        defer { service.cancel() }
        do {
            let challenge: Challenge = try await service.get("/api/auth/captcha")
            guard !Task.isCancelled, API.normalized(address) == server else { return }
            guard !challenge.captcha_id.isEmpty, challenge.image != nil else { throw ServiceError.message("无法读取验证码，请重试。") }
            if captcha == nil, !register, user.isEmpty, password.isEmpty {
                do {
                    if let name = try Vault.rememberedUsername(for: server) {
                        user = name
                        fillPassword()
                    }
                } catch { session.message = error.localizedDescription }
            }
            captcha = challenge
            focus = user.isEmpty ? .username : (password.isEmpty ? .password : .code)
        } catch {
            guard !Task.isCancelled else { return }
            captcha = nil
            session.message = error.localizedDescription
        }
    }

    private func submit() async {
        guard !busy, !Task.isCancelled else { return }
        let attempt = UUID()
        session.loginAttempt = attempt
        guard let captcha, let server = API.normalized(address) else { return await loadCode() }
        guard ready else { return }
        busy = true
        defer { busy = false }
        let service = API(server: server)
        defer { service.cancel() }
        do {
            let auth: AuthResult = try await service.send(register ? "/api/auth/register" : "/api/auth/login",
                body: ["username": user, "password": password, "captcha_id": captcha.captcha_id, "captcha_code": code])
            guard !Task.isCancelled, session.loginAttempt == attempt, !session.signedIn else { return }
            try session.activate(auth, at: server)
            if remember {
                do { try Vault.remember(password, for: server, username: user) }
                catch {
                    let alert = NSAlert(error: error)
                    alert.messageText = "已登录，但密码未保存"
                    alert.runModal()
                }
            }
        } catch {
            guard !Task.isCancelled, session.loginAttempt == attempt else { return }
            session.message = error.localizedDescription
            await loadCode(keepMessage: true)
        }
    }
}
