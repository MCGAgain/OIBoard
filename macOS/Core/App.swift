import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var session: Session?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let session, session.dirty || session.draft != nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "有尚未保存的错题笔记"
        alert.informativeText = "退出 OIBoard 后，暂存的内容将丢失。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "放弃并退出")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

@main struct OIBoardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var session = Session()
    @State private var expandedSidebar = UserDefaults.standard.object(forKey: "expandedSidebar") as? Bool ?? true
    @State private var activationTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("OIBoard", id: "main") {
            ZStack {
                // Single full-window backdrop mounted at root so the detached Liquid Glass Dock
                // floats over it and sidebar toggles never rescale or redraw the backdrop.
                BoardBackdrop()
                if session.signedIn {
                    Workspace(expanded: $expandedSidebar)
                } else {
                    Group {
                        if session.restoring {
                            ProgressView("正在恢复登录…")
                                .padding(24)
                                .boardSurface()
                        } else {
                            LoginView()
                        }
                    }
                    .navigationTitle("")
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                }
            }
            .frame(minWidth: 900, maxWidth: .infinity, minHeight: 640, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: session.signedIn)
            .buttonBorderShape(.capsule)
            .boardAppearance(.shared)
            .environment(session)
            .environment(session.events)
            .onAppear {
                BoardAppearance.shared.applyAppearance()
                BoardBackdrop.prewarm()
                delegate.session = session
                session.showWindow = { openWindow(id: "main") }
                session.start()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                activationTask?.cancel()
                activationTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    session.refreshIfNeeded()
                }
            }
            .onOpenURL { url in
                guard url.scheme == "oiboard" else { return }
                session.openPage(url.host == "contests" ? .contests : .growth)
            }
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1240, height: 830)
        .commands {
            CommandMenu("看板") {
                Button(expandedSidebar ? "隐藏侧边栏" : "显示侧边栏") {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.03)) {
                        expandedSidebar.toggle()
                    }
                }
                .keyboardShortcut("s", modifiers: [.option, .command])
                .disabled(!session.signedIn)
                Divider()
                ForEach(Page.allCases.enumerated(), id: \.element.id) { index, page in
                    Button(page.rawValue) { session.openPage(page) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                        .disabled(!session.signedIn)
                }
                Divider()
                Button("刷新数据") { session.refresh(manual: true) }
                    .keyboardShortcut("r")
                    .disabled(!session.signedIn)
            }
        }

        MenuBarExtra("OIBoard", systemImage: "chart.xyaxis.line") {
            MenuSurface()
                .boardAppearance(.shared)
                .environment(session)
                .environment(session.events)
                .onAppear {
                    BoardAppearance.shared.applyAppearance()
                    session.showWindow = { openWindow(id: "main") }
                }
        }
        .menuBarExtraStyle(.window)
    }
}

struct Workspace: View {
    @Binding var expanded: Bool
    @Environment(Session.self) private var session
    @Environment(EventsStore.self) private var events
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var growth = GrowthCache()
    @State private var inbox = false
    @Namespace private var sidebarHighlight

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.04) }
    private var dockMotion: Animation? { reduceMotion ? nil : .snappy(duration: 0.25, extraBounce: 0.03) }
    private let dockWidth: CGFloat = 204
    private let dockMargin: CGFloat = 12

    var body: some View {
        @Bindable var session = session
        HStack(alignment: .top, spacing: 0) {
            // Detached big-R-corner macOS 27 Floating Liquid Glass Dock sidebar.
            if expanded {
                WorkspaceSidebarDock(
                    selectedPage: session.page,
                    username: session.username,
                    namespace: sidebarHighlight,
                    reduceMotion: reduceMotion
                ) { page in
                    withAnimation(motion) { session.navigate(to: page) }
                }
                .frame(width: dockWidth)
                .padding(.leading, dockMargin)
                .padding(.top, 6)
                .padding(.bottom, dockMargin)
                .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }

            VStack(spacing: 0) {
                if session.page != .mistakes, let error = session.mistakeEditor.saveError {
                    HStack(spacing: BoardMetrics.itemSpacing) {
                        Label(error, systemImage: "exclamationmark.triangle").textSelection(.enabled)
                        Spacer()
                        Button("返回错题集") {
                            withAnimation(motion) { session.navigate(to: .mistakes) }
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                    }
                    .padding(BoardMetrics.barPadding)
                    .boardSurface(radius: BoardMetrics.subcardRadius)
                    .padding(.horizontal, BoardMetrics.pagePadding)
                    .padding(.top, BoardMetrics.barPadding)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
                ZStack(alignment: .topLeading) {
                    WorkspacePageContent(page: session.page, growth: growth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .id(session.page)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8)))
                }
                .animation(motion, value: session.page)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(dockMotion, value: expanded)
        .navigationTitle(session.page.title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar { toolbarItems }
        .onChange(of: expanded) {
            UserDefaults.standard.set(expanded, forKey: "expandedSidebar")
        }
        .onChange(of: session.page) { inbox = false }
        .task(id: completedRevision) {
            guard let completedRevision else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard session.pageRefresh?.revision == completedRevision else { return }
            withAnimation(motion) { session.pageRefresh = nil }
        }
        .onAppear {
            DispatchQueue.main.async {
                if let window = NSApp.keyWindow ?? NSApp.mainWindow,
                   !(window.firstResponder is NSText || window.firstResponder is NSTextField) {
                    window.makeFirstResponder(nil)
                }
            }
        }
        .onDisappear { session.pageRefresh = nil }
        .confirmationDialog("笔记还没有保存", isPresented: $session.confirmNavigation) {
            Button("保留草稿并切换") {
                withAnimation(motion) { session.continueNavigation() }
            }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("草稿将暂存在内存中，退出应用前请保存。")
        }
    }

    private var completedRevision: Int? {
        guard let refresh = session.pageRefresh, !refresh.pending else { return nil }
        return refresh.revision
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                withAnimation(dockMotion) { expanded.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : expanded)
            }
            .focusEffectDisabled()
            .help(expanded ? "隐藏侧边栏 ⌥⌘S" : "显示侧边栏 ⌥⌘S")
            .accessibilityLabel(expanded ? "隐藏侧边栏" : "显示侧边栏")
        }
        if let refresh = session.pageRefresh {
            ToolbarItem(placement: .status) {
                Text(refresh.pending ? "正在更新当前页…" : (refresh.failed ? "当前页更新失败" : "当前页已更新"))
                    .font(.callout)
                    .foregroundStyle(refresh.failed ? .orange : .secondary)
                    .transition(.opacity)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                session.refresh(manual: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeating, isActive: session.pageRefresh?.pending == true && !reduceMotion)
            }
            .focusEffectDisabled()
            .disabled(session.pageRefresh?.pending == true)
            .help("刷新数据 ⌘R")
            .accessibilityLabel("刷新数据")

            Button {
                inbox.toggle()
            } label: {
                Image(systemName: "bell")
                    .symbolEffect(.wiggle, value: inbox && !reduceMotion)
                    .overlay(alignment: .topTrailing) {
                        if (events.inbox.value?.mistakes.due_today ?? 0) > 0 {
                            Circle()
                                .fill(.orange)
                                .frame(width: 7, height: 7)
                                .offset(x: 2, y: -2)
                        }
                    }
            }
            .focusEffectDisabled()
            .popover(isPresented: $inbox) { InboxView() }
            .help("比赛与复习提醒")
            .accessibilityLabel("比赛与复习提醒")
        }
    }
}

private struct WorkspaceSidebarDock: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let selectedPage: Page
    let username: String
    let namespace: Namespace.ID
    let reduceMotion: Bool
    let onSelect: (Page) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BoardMetrics.dockRadius, style: .continuous)
        let solid = opaque || contrast == .increased
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: BoardMetrics.sectionSpacing) {
                    sidebarSection("看板", pages: [.growth, .contests, .submissions, .mistakes])
                    sidebarSection("管理", pages: [.settings])
                }
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)

            Divider().opacity(0.45).padding(.horizontal, 14)

            HStack(spacing: BoardMetrics.tightSpacing) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(username)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: .infinity)
        .containerShape(shape)
        .background {
            if solid {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                    .overlay { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.16), lineWidth: 1) }
            } else {
                Color.clear.glassEffect(.regular, in: shape)
            }
        }
    }

    private func sidebarSection(_ title: String, pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            ForEach(pages) { page in
                SidebarNavRow(
                    page: page,
                    selected: selectedPage == page,
                    namespace: namespace,
                    reduceMotion: reduceMotion
                ) {
                    onSelect(page)
                }
            }
        }
    }
}

private struct SidebarNavRow: View {
    @Environment(\.colorScheme) private var scheme
    let page: Page
    let selected: Bool
    let namespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(12)), isUniform: true)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 20, alignment: .center)
                    .symbolVariant(selected ? .fill : .none)
                    .symbolEffect(.bounce, value: selected && !reduceMotion)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(page.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.84))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if selected {
                    shape.fill(
                        scheme == .dark
                            ? Color.white.opacity(0.12)
                            : Color.white.opacity(0.55)
                    )
                    .overlay {
                        shape.stroke(
                            scheme == .dark
                                ? Color.white.opacity(0.18)
                                : Color.white.opacity(0.85),
                            lineWidth: 0.75
                        )
                    }
                    .matchedGeometryEffect(id: "sidebar-selection", in: namespace)
                } else if hovered {
                    shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WorkspacePageContent: View {
    let page: Page
    let growth: GrowthCache

    var body: some View {
        switch page {
        case .growth: GrowthView(cache: growth)
        case .submissions: SubmissionsView()
        case .contests: ContestsView()
        case .mistakes: MistakesView()
        case .settings: AccountSettingsView()
        }
    }
}
