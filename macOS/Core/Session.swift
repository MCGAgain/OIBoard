import SwiftUI

struct MistakeSeed: Equatable {
    let platform, problemID, title, url: String
}

struct Identity: Decodable, Sendable { let id: Int; let username: String }
struct AuthResult: Decodable, Sendable { let token: String; let user: Identity }
private struct Profile: Decodable, Sendable { let user: Identity }

@MainActor @Observable final class Session {
    var server = UserDefaults.standard.string(forKey: "server") ?? ""
    private(set) var api = API(server: "")
    private(set) var username = ""
    private(set) var signedIn = false
    var restoring = true
    var canRetryRestore = false
    var autoLogin = UserDefaults.standard.object(forKey: "autoLogin") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoLogin, forKey: "autoLogin")
            if !autoLogin {
                canRetryRestore = false
                if !server.isEmpty { Vault.remove(server) }
            }
        }
    }
    var message = ""
    var page = Page.growth {
        didSet {
            guard page != oldValue else { return }
            pageRefresh = nil
            if oldValue == .mistakes { mistakeEditor.leavePage() }
        }
    }
    var pageRefresh: PageRefresh?
    var confirmNavigation = false
    private var destination = Page.growth
    var loginAttempt: UUID?
    var revision = 0
    var submissionFilter: (date: String, platform: String)?
    var mistakeSeed: MistakeSeed?
    var dueOnly = false
    var mistakeEditor = MistakeEditor()
    var dirty: Bool { mistakeEditor.dirty }
    var savingMistake: Bool { mistakeEditor.saving }
    var draft: RecordDraft? { dirty ? mistakeEditor.note : nil }
    var showWindow: () -> Void = {}
    let events = EventsStore()
    let filters = WorkspaceFilters()
    private var userID: Int?
    private var generation = UUID()
    private var lastRefresh = Date.distantPast
    private var updates: Task<Void, Never>?

    private var timer: Task<Void, Never>?
    func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            await self?.restore()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(900), tolerance: .seconds(30)) } catch { break }
                self?.refreshIfNeeded()
            }
        }
    }

    func restore() async {
        guard restoring else { return }
        defer { restoring = false }
        canRetryRestore = false
        guard autoLogin, let address = API.normalized(server),
              let token = await Vault.asyncToken(for: address) else {
            events.reset()
            WidgetSnapshot.clear()
            return
        }
        let attempt = UUID()
        loginAttempt = attempt
        let probe = API(server: address, token: token)
        defer { probe.cancel() }
        do {
            let profile: Profile = try await probe.get("/api/auth/me")
            guard loginAttempt == attempt, autoLogin, !signedIn, !Task.isCancelled else { return }
            try activate(AuthResult(token: token, user: profile.user), at: address, restoring: true)
        } catch ServiceError.expired {
            guard loginAttempt == attempt else { return }
            Vault.remove(address)
            WidgetSnapshot.clear()
            events.reset()
            message = "登录已过期，请重新登录"
        } catch {
            guard loginAttempt == attempt, !Task.isCancelled else { return }
            canRetryRestore = autoLogin
            message = "暂时无法恢复登录。请检查网络后重试，或手动登录。"
        }
    }

    func retryRestore() {
        guard canRetryRestore, !restoring, !signedIn else { return }
        restoring = true
        Task { await restore() }
    }

    func activate(_ auth: AuthResult, at address: String, restoring: Bool = false) throws {
        guard draft == nil || (address == server && auth.user.id == userID) else {
            throw ServiceError.message("仍有其他账号的草稿，请先恢复原账号或放弃草稿。")
        }
        if !restoring {
            if autoLogin { try Vault.store(auth.token, for: address) }
            else { Vault.remove(address) }
            events.reset()
            WidgetSnapshot.clear()
        }
        loginAttempt = nil
        canRetryRestore = false
        server = address
        UserDefaults.standard.set(address, forKey: "server")
        userID = auth.user.id
        username = auth.user.username
        let current = UUID()
        generation = current
        updates?.cancel()
        api.cancel()
        api = API(server: address, token: auth.token) { [weak self] in
            await self?.expire(current)
        }
        message = ""
        signedIn = true
        if draft != nil { page = .mistakes }
        events.bind(self)
        refresh()
    }

    private func expire(_ current: UUID) {
        guard generation == current else { return }
        clearSession()
        message = draft == nil ? "会话已过期，请重新登录" : "笔记已临时保留，请用原账号重新登录。"
    }

    func logout() {
        let remote = api.logoutTransport()
        mistakeEditor = MistakeEditor()
        userID = nil
        clearSession()
        Task {
            let _: Ack? = try? await remote.send("/api/auth/logout", body: [String:String]())
            remote.cancel()
        }
    }

    private func clearSession() {
        generation = UUID()
        updates?.cancel()
        api.cancel()
        mistakeEditor.resetSession()
        pageRefresh = nil
        confirmNavigation = false
        api = API(server: "")
        Vault.remove(server)
        events.reset()
        filters.reset()
        WidgetSnapshot.clear()
        signedIn = false
        username = ""
        page = .growth
        submissionFilter = nil
        mistakeSeed = nil
        dueOnly = false
    }

    func refreshIfNeeded() {
        if Date().timeIntervalSince(lastRefresh) >= 60 { refresh() }
    }

    func report(_ part: PageRefresh.Part, failed: Bool, revision: Int) {
        pageRefresh?.report(part, failed: failed, revision: revision)
    }

    func refresh(manual: Bool = false) {
        guard signedIn else { return }
        lastRefresh = Date()
        updates?.cancel()
        api = api.nextRefresh()
        revision += 1
        pageRefresh = manual ? PageRefresh(page, revision: revision) : nil
        updates = Task { [weak self, api, events, revision] in
            guard !Task.isCancelled else { return }
            async let widget: Void = WidgetSnapshot.update(api: api)
            await events.refresh(api: api)
            guard !Task.isCancelled else { return }
            self?.report(.contests, failed: events.schedule.failed, revision: revision)
            await widget
        }
    }

    func navigate(to target: Page) {
        if dirty && page == .mistakes && target != page {
            destination = target
            confirmNavigation = true
        } else { page = target }
    }

    func continueNavigation() { page = destination }

    func openPage(_ page: Page) {
        navigate(to: page)
        showWindow()
        NSApp.activate()
    }

    func showSubmissions(date: String, platform: String) {
        submissionFilter = (date, platform)
        page = .submissions
    }

    func showMistake(platform: String, problemID: String, title: String, url: String) {
        mistakeSeed = MistakeSeed(platform: platform, problemID: problemID, title: title, url: url)
        page = .mistakes
    }

    func showDue() { dueOnly = true; openPage(.mistakes) }

    func openContest(_ url: String) {
        guard let link = URL(string: url), ["https", "http"].contains(link.scheme?.lowercased()), link.host != nil else { return }
        NSWorkspace.shared.open(link)
    }
}
