import SwiftUI
import AppKit
import ImageIO

/// Apple HIG 4pt/8pt layout & macOS 27 big concentric corner tokens shared across OIBoard macOS.
enum BoardMetrics {
    static let pagePadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 16
    static let cardPadding: CGFloat = 16
    static let barPadding: CGFloat = 12
    static let itemSpacing: CGFloat = 12
    static let tightSpacing: CGFloat = 8

    static let dockRadius: CGFloat = 24
    static let modalRadius: CGFloat = 24
    static let cardRadius: CGFloat = 24
    static let innerCardRadius: CGFloat = 14
    static let subcardRadius: CGFloat = 14
    static let badgeRadius: CGFloat = 8
}

enum BoardMode: String, CaseIterable, Identifiable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor @Observable final class BoardAppearance {
    static let shared = BoardAppearance()
    private let defaults: UserDefaults
    private let file: URL

    private var appearanceTask: Task<Void, Never>?

    var mode: BoardMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "appearance.mode")
            if self === Self.shared { scheduleAppearanceApply() }
        }
    }

    var rgb: Int { didSet { defaults.set(rgb, forKey: "appearance.rgb") } }

    var showPlatformIssueBanner: Bool {
        didSet { defaults.set(showPlatformIssueBanner, forKey: "ui.showPlatformIssueBanner") }
    }

    private(set) var wallpaper: CGImage?

    init(defaults: UserDefaults = .standard, directory: URL = URL.applicationSupportDirectory.appending(path: "OIBoard")) {
        self.defaults = defaults
        file = directory.appending(path: "wallpaper.png")
        mode = BoardMode(rawValue: defaults.string(forKey: "appearance.mode") ?? "") ?? .system
        rgb = defaults.object(forKey: "appearance.rgb") as? Int ?? -1
        showPlatformIssueBanner = defaults.object(forKey: "ui.showPlatformIssueBanner") as? Bool ?? true
        if FileManager.default.fileExists(atPath: file.path) { wallpaper = try? Self.decode(file) }
    }

    /// Applies appearance immediately (used at launch).
    func applyAppearance() {
        appearanceTask?.cancel()
        guard let app = NSApp else { return }
        let target = mode.nsAppearance
        if app.appearance?.name != target?.name {
            app.appearance = target
        }
    }

    /// Defers `NSApp.appearance` flip slightly past the segmented control's Liquid Glass thumb
    /// spring animation (~150ms) so the thumb glides at 120Hz without main-thread frame hitching.
    private func scheduleAppearanceApply() {
        appearanceTask?.cancel()
        let target = mode.nsAppearance
        appearanceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let app = NSApp else { return }
            if app.appearance?.name != target?.name {
                app.appearance = target
            }
        }
    }

    static func color(_ value: Int) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    var accent: Color? { rgb < 0 ? nil : Self.color(rgb) }
    var color: Color {
        get { accent ?? Color(nsColor: .controlAccentColor) }
        set {
            guard let c = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
            rgb = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
        }
    }

    nonisolated private static func decode(_ url: URL) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3200,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    @concurrent private static func prepare(_ url: URL, destination: URL) async throws -> CGImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let image = try decode(url)
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (bytes as Data).write(to: destination, options: .atomic)
        return image
    }

    func install(_ url: URL) async throws { wallpaper = try await Self.prepare(url, destination: file) }

    func resetWallpaper() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        wallpaper = nil
    }
}

extension View {
    func boardAppearance(_ appearance: BoardAppearance) -> some View {
        self
            .tint(appearance.accent)
            .symbolRenderingMode(.hierarchical)
            .onAppear { appearance.applyAppearance() }
    }

    func boardSurface(radius: CGFloat = BoardMetrics.cardRadius) -> some View {
        modifier(BoardSurface(radius: radius))
    }

    func boardField(invalid: Bool = false, shape: TextInputBorderShape = .roundedRectangle) -> some View {
        modifier(BoardField(invalid: invalid, shape: shape))
    }
}

/// Keeps the NSWindow backing color matched to the active theme so Stage Manager /
/// background resume never flashes a black backing-store mask.
struct WindowBackdropSync: NSViewRepresentable {
    let scheme: ColorScheme

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { updateWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        updateWindow(nsView.window)
    }

    private func updateWindow(_ window: NSWindow?) {
        guard let window else { return }
        let color = scheme == .dark
            ? NSColor(red: 0.031, green: 0.067, blue: 0.125, alpha: 1)
            : NSColor(red: 0.659, green: 0.737, blue: 0.824, alpha: 1)
        if window.backgroundColor != color {
            window.backgroundColor = color
        }
    }
}

/// Minimalist macOS 27 GPU MeshGradient backdrop tuned to showcase Liquid Glass refraction
/// without color clutter or glare in Light Mode.
struct BoardMeshBackdrop: View {
    let scheme: ColorScheme

    private static let points: [SIMD2<Float>] = [
        [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
        [0.0, 0.5], [0.52, 0.46], [1.0, 0.5],
        [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
    ]

    private static let lightColors: [Color] = [
        Color(red: 0.608, green: 0.698, blue: 0.800), // #9BB2CC
        Color(red: 0.694, green: 0.765, blue: 0.847), // #B1C3D8
        Color(red: 0.643, green: 0.722, blue: 0.808), // #A4B8CE
        Color(red: 0.682, green: 0.753, blue: 0.835), // #AEC0D5
        Color(red: 0.769, green: 0.824, blue: 0.886), // #C4D2E2
        Color(red: 0.612, green: 0.694, blue: 0.788), // #9CB1C9
        Color(red: 0.588, green: 0.675, blue: 0.776), // #96ACC6
        Color(red: 0.667, green: 0.749, blue: 0.839), // #AABFD6
        Color(red: 0.561, green: 0.651, blue: 0.761)  // #8FA6C2
    ]

    private static let darkColors: [Color] = [
        Color(red: 0.027, green: 0.051, blue: 0.102), // #070D1A
        Color(red: 0.055, green: 0.102, blue: 0.188), // #0E1A30
        Color(red: 0.031, green: 0.067, blue: 0.125), // #081120
        Color(red: 0.047, green: 0.090, blue: 0.169), // #0C172B
        Color(red: 0.078, green: 0.141, blue: 0.259), // #142442
        Color(red: 0.039, green: 0.082, blue: 0.153), // #0A1527
        Color(red: 0.024, green: 0.043, blue: 0.086), // #060B16
        Color(red: 0.051, green: 0.098, blue: 0.180), // #0D192E
        Color(red: 0.027, green: 0.055, blue: 0.110)  // #070E1C
    ]

    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: Self.points,
            colors: scheme == .dark ? Self.darkColors : Self.lightColors,
            smoothsColors: true
        )
    }
}

/// Lightweight thumbnail preview for Settings without mounting a second WindowBackdropSync.
struct BoardBackdropThumbnail: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let custom = BoardAppearance.shared.wallpaper {
            Image(decorative: custom, scale: 1)
                .resizable()
                .scaledToFill()
        } else {
            BoardMeshBackdrop(scheme: scheme)
                .overlay {
                    if let accent = BoardAppearance.shared.accent {
                        accent.opacity(scheme == .dark ? 0.10 : 0.06)
                    }
                }
        }
    }
}

struct BoardBackdrop: View {
    @MainActor static func prewarm() {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let custom = BoardAppearance.shared.wallpaper {
                GeometryReader { proxy in
                    Image(decorative: custom, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay {
                            scheme == .dark ? Color.black.opacity(0.30) : Color.black.opacity(0.08)
                        }
                }
            } else {
                BoardMeshBackdrop(scheme: scheme)
                    .overlay {
                        if let accent = BoardAppearance.shared.accent {
                            accent.opacity(scheme == .dark ? 0.10 : 0.06)
                        }
                    }
            }
        }
        .background { WindowBackdropSync(scheme: scheme) }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Native macOS 27 Liquid Glass surface with concentric container shape propagation
/// and automatic accessibility degradation for Reduce Transparency / Increase Contrast.
private struct BoardSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let strong = contrast == .increased
        content
            .containerShape(shape)
            .background {
                if opaque || strong {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                        .overlay {
                            shape.strokeBorder(.primary.opacity(strong ? 0.55 : 0.16), lineWidth: strong ? 1.5 : 1)
                        }
                } else {
                    Color.clear.glassEffect(.regular, in: shape)
                }
            }
    }
}

/// Native macOS 27 bordered text input with non-intrusive validation feedback.
private struct BoardField: ViewModifier {
    let invalid: Bool
    let shape: TextInputBorderShape
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let error = invalid && enabled
        content
            .textFieldStyle(.bordered)
            .textInputBorderShape(shape)
            .overlay {
                if error {
                    shape.strokeBorder(.red, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHint("输入有误", isEnabled: error)
    }
}

/// Real AppKit `NSSegmentedControl` configured with macOS 27 `.tabs` role and `.capsule` shape
/// so the OS renders genuine Liquid Glass lens refraction, press expansion, and fluid drag tracking.
struct NativeSegmentedControl<Selection: Hashable>: NSViewRepresentable {
    let options: [Selection]
    @Binding var selection: Selection
    var distribution: NSSegmentedControl.Distribution = .fillEqually
    let label: (Selection) -> String

    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .selectOne
        control.segmentStyle = .automatic
        control.role = .tabs
        control.borderShape = .capsule
        control.segmentDistribution = distribution
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        sync(control)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        sync(control)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let fitting = nsView.fittingSize
        if let width = proposal.width, width.isFinite, width > 0 {
            return CGSize(width: max(fitting.width, width), height: fitting.height)
        }
        return fitting
    }

    private func sync(_ control: NSSegmentedControl) {
        let titles = options.map(label)
        if control.segmentCount != titles.count {
            control.segmentCount = titles.count
        }
        for (index, title) in titles.enumerated() where control.label(forSegment: index) != title {
            control.setLabel(title, forSegment: index)
        }
        // Diff-guard all visual properties so AppKit's in-flight Liquid Glass animation is never interrupted.
        if control.role != .tabs { control.role = .tabs }
        if control.borderShape != .capsule { control.borderShape = .capsule }
        if control.segmentDistribution != distribution { control.segmentDistribution = distribution }
        if control.controlSize != nsControlSize { control.controlSize = nsControlSize }
        if control.isEnabled != isEnabled { control.isEnabled = isEnabled }
        let targetIndex = options.firstIndex(of: selection) ?? -1
        if control.selectedSegment != targetIndex {
            control.selectedSegment = targetIndex
        }
    }

    private var nsControlSize: NSControl.ControlSize {
        switch controlSize {
        case .mini: .mini
        case .small: .small
        case .large: .large
        case .extraLarge: .extraLarge
        default: .regular
        }
    }

    @MainActor final class Coordinator: NSObject {
        var parent: NativeSegmentedControl
        init(_ parent: NativeSegmentedControl) { self.parent = parent }

        @objc func changed(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            guard parent.options.indices.contains(index) else { return }
            let chosen = parent.options[index]
            if parent.selection != chosen {
                parent.selection = chosen
            }
        }
    }
}

/// Real AppKit `NSPopUpButton` configured with macOS 27 `.glass` bezel and `.capsule` shape
/// for genuine Liquid Glass pop-up refraction and native press-drag-release menu selection.
struct NativeGlassPopUp<Selection: Hashable>: NSViewRepresentable {
    let title: String
    let options: [Selection]
    @Binding var selection: Selection
    let label: (Selection) -> String

    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.bezelStyle = .glass
        button.borderShape = .capsule
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        sync(button)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        sync(button)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        nsView.fittingSize
    }

    private func sync(_ button: NSPopUpButton) {
        let titles = options.map(label)
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }
        if button.bezelStyle != .glass { button.bezelStyle = .glass }
        if button.borderShape != .capsule { button.borderShape = .capsule }
        if button.controlSize != nsControlSize { button.controlSize = nsControlSize }
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
        if button.accessibilityLabel() != title { button.setAccessibilityLabel(title) }
        if let index = options.firstIndex(of: selection), button.indexOfSelectedItem != index {
            button.selectItem(at: index)
        }
    }

    private var nsControlSize: NSControl.ControlSize {
        switch controlSize {
        case .mini: .mini
        case .small: .small
        case .large: .large
        case .extraLarge: .extraLarge
        default: .regular
        }
    }

    @MainActor final class Coordinator: NSObject {
        var parent: NativeGlassPopUp
        init(_ parent: NativeGlassPopUp) { self.parent = parent }

        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard parent.options.indices.contains(index) else { return }
            let chosen = parent.options[index]
            if parent.selection != chosen {
                parent.selection = chosen
            }
        }
    }
}
