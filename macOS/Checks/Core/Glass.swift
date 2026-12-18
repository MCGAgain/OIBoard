import SwiftUI
import AppKit

private struct FocusForm: View {
    @FocusState private var selected: Int?
    let changed: (Int?) -> Void
    var body: some View {
        VStack {
            TextField("账号", text: .constant("Test")).focused($selected, equals: 1).boardField()
            SecureField("密码", text: .constant("")).focused($selected, equals: 2).boardField()
        }.padding().boardSurface().onChange(of: selected) { changed(selected) }
    }
}

private struct NativeControlsHarness: View {
    @State private var mode = BoardMode.system
    @State private var enabled = true
    @State private var checked = false
    @State private var choice = "cf"
    @State private var query = ""
    var body: some View {
        VStack(spacing: 12) {
            NativeSegmentedControl(options: BoardMode.allCases, selection: $mode) { $0.rawValue }
            Toggle("比赛提醒", isOn: $enabled).toggleStyle(.switch)
            Toggle("自动登录", isOn: $checked).toggleStyle(.checkbox)
            NativeGlassPopUp(title: "平台", options: ["cf", "luogu"], selection: $choice) { $0 == "cf" ? "Codeforces" : "洛谷" }
            TextField("搜索", text: $query).boardField(shape: .capsule)
            GlassEffectContainer(spacing: 8) {
                HStack {
                    Button("取消") {}.buttonStyle(.glass)
                    Button("保存") {}.buttonStyle(.glassProminent)
                }
            }
        }
        .padding(16)
        .boardSurface()
    }
}

@main struct GlassCheck {
    @MainActor static func main() throws {
        // Verify validation border overlay differentiates valid vs invalid and suppresses errors when disabled.
        func render(_ scheme: ColorScheme, invalid: Bool = false, disabled: Bool = false) throws -> Data {
            let content = Color.clear.frame(width: 120, height: 24)
                .boardField(invalid: invalid).disabled(disabled).environment(\.colorScheme, scheme)
            guard let image = ImageRenderer(content: content).cgImage,
                  let data = image.dataProvider?.data else { throw CocoaError(.coderInvalidValue) }
            let pixel = image.bitsPerPixel / 8
            let start = image.width / 2 * pixel
            return (data as Data).subdata(in: start..<(start + pixel))
        }

        for scheme in [ColorScheme.light, .dark] {
            let normal = try render(scheme)
            let error = try render(scheme, invalid: true)
            let disabled = try render(scheme, disabled: true)
            let disabledError = try render(scheme, invalid: true, disabled: true)
            precondition(normal != error, "Validation errors should be visible")
            precondition(disabled == disabledError, "Disabled fields suppress validation feedback")
        }
        print("Field validation overlay checks passed")

        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 380, height: 180),
                              styleMask: .titled, backing: .buffered, defer: false)
        var selection: Int?
        let host = NSHostingView(rootView: FocusForm { selection = $0 })
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        func descendants<T: NSView>(_ view: NSView, as type: T.Type) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for sub in view.subviews { found.append(contentsOf: descendants(sub, as: type)) }
            return found
        }

        let fields = descendants(host, as: NSTextField.self)
        guard fields.count == 2 else { print("Expected two native fields: \(fields)"); exit(1) }
        for (i, field) in fields.enumerated() {
            guard window.makeFirstResponder(field) else { print("Cannot focus field"); exit(1) }
            let deadline = Date.now.addingTimeInterval(1)
            while selection != i + 1 && Date.now < deadline { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
            guard selection == i + 1 else { print("Missing focus for field \(i), got \(String(describing: selection))"); exit(1) }
        }
        print("Hosted login and password focus passed")

        let controlsWindow = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 320),
                                      styleMask: .titled, backing: .buffered, defer: false)
        let controlsHost = NSHostingView(rootView: NativeControlsHarness())
        controlsWindow.contentView = controlsHost
        controlsHost.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.05))
        let segments = descendants(controlsHost, as: NSSegmentedControl.self)
        let popups = descendants(controlsHost, as: NSPopUpButton.self)
        let switches = descendants(controlsHost, as: NSSwitch.self)
        let textFields = descendants(controlsHost, as: NSTextField.self)
        precondition(segments.count == 1 && segments[0].segmentCount == 3, "Expected native NSSegmentedControl with 3 segments")
        precondition(segments[0].role == .tabs && segments[0].borderShape == .capsule, "Expected macOS 27 Liquid Glass tabs capsule segmented control")
        precondition(popups.count == 1 && popups[0].bezelStyle == .glass && popups[0].borderShape == .capsule, "Expected macOS 27 Liquid Glass capsule NSPopUpButton")
        precondition(switches.count == 1, "Expected native NSSwitch")
        precondition(textFields.count >= 1, "Expected native NSTextField")
        print("Native macOS 27 Liquid Glass AppKit controls verified: NSSegmentedControl(.tabs/.capsule), NSPopUpButton(.glass/.capsule), NSSwitch, NSTextField")
    }
}
