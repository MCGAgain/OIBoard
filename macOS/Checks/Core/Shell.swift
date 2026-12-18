import AppKit

@main struct ShellCheck {
    static func main() throws {
        let app = try String(contentsOfFile: "Core/App.swift", encoding: .utf8)
        let design = try String(contentsOfFile: "Core/BoardGlass.swift", encoding: .utf8)
        let charts = try String(contentsOfFile: "Growth/GrowthCharts.swift", encoding: .utf8)
        let accounts = try String(contentsOfFile: "Accounts/AccountSettingsView.swift", encoding: .utf8)
        let events = try String(contentsOfFile: "Events/EventViews.swift", encoding: .utf8)
        let growth = try String(contentsOfFile: "Growth/GrowthView.swift", encoding: .utf8)
        let submissions = try String(contentsOfFile: "Records/SubmissionsView.swift", encoding: .utf8)
        let mistakes = try String(contentsOfFile: "Records/MistakesView.swift", encoding: .utf8)
        let login = try String(contentsOfFile: "Core/Login.swift", encoding: .utf8)
        let allUI = [app, design, charts, accounts, events, growth, submissions, mistakes, login].joined(separator: "\n")

        for name in ["light", "dark"] {
            let macPath = "Resources/bg-\(name).svg"
            let webPath = "../static/bg-\(name).svg"
            let macImage = NSImage(contentsOfFile: macPath)
            let webImage = NSImage(contentsOfFile: webPath)
            precondition(macImage?.size == NSSize(width: 1920, height: 1080), "macOS bg-\(name).svg size mismatch")
            precondition(webImage?.size == NSSize(width: 1920, height: 1080), "Web bg-\(name).svg size mismatch")
            let macData = try Data(contentsOf: URL(fileURLWithPath: macPath))
            let webData = try Data(contentsOf: URL(fileURLWithPath: webPath))
            precondition(macData != webData, "Approach A requires platform-tailored SVG artwork for \(name)")
        }

        let checks: [String: Bool] = [
            "separated big-radius Liquid Glass Dock sidebar with sliding selection": app.contains("BoardMetrics.dockRadius")
                && app.contains("WorkspaceSidebarDock")
                && app.contains(".glassEffect(.regular, in: shape)")
                && app.contains("matchedGeometryEffect(id: \"sidebar-selection\"")
                && app.contains(".symbolEffect(.bounce"),
            "native MenuBarExtra": app.contains("MenuBarExtra(") && app.contains(".menuBarExtraStyle(.window)") && !app.contains("StatusPanel"),
            "native toolbar and transparent background": app.contains(".toolbar {")
                && app.contains("ToolbarItem(placement: .navigation)")
                && app.components(separatedBy: ".toolbarBackgroundVisibility(.hidden, for: .windowToolbar)").count >= 2,
            "page transitions and symbol effects": app.contains(".offset(y: 8)")
                && app.contains(".symbolEffect(.rotate"),
            "native Liquid Glass card surface with concentric containerShape": design.contains(".glassEffect(.regular, in: shape)")
                && design.contains(".containerShape(shape)"),
            "minimalist MeshGradient backdrop and window background sync": design.contains("BoardMeshBackdrop")
                && design.contains("MeshGradient(")
                && design.contains("WindowBackdropSync")
                && design.contains("BoardBackdropThumbnail"),
            "macOS 27 concentric corners and item-bound alerts": growth.contains("ConcentricRectangle(")
                && mistakes.contains("ConcentricRectangle(")
                && app.contains("ConcentricRectangle(")
                && accounts.contains(".alert(\"解除绑定？\", item: $removal)"),
            "true NSApp appearance follow-system with deferred apply": design.contains("app.appearance = target")
                && design.contains("scheduleAppearanceApply")
                && !design.contains(".preferredColorScheme("),
            "unified Apple SF Symbols and HIG metrics": design.contains("enum BoardMetrics")
                && design.contains(".symbolRenderingMode(.hierarchical)")
                && !events.contains("applicationIconImage"),
            "no soft-deprecated accentColor modifier": !design.contains(".accentColor("),
            "continuous glass Sync button without layout shift": growth.contains(".allowsHitTesting(!syncing)")
                && !growth.contains(".buttonStyle(.glassProminent).disabled(syncing)"),
            "permanent platform issue banner toggle": design.contains("showPlatformIssueBanner")
                && growth.contains("showPlatformIssueBanner")
                && events.contains("showPlatformIssueBanner"),
            "removed custom control wrappers": !allUI.contains("BoardActionStyle")
                && !allUI.contains("BoardSegments")
                && !allUI.contains("BoardSwitch")
                && !allUI.contains("BoardChoice")
                && !allUI.contains("BoardCheck")
                && !allUI.contains("SidebarGlass")
                && !allUI.contains("insideBoardSurface")
                && !allUI.contains(".buttonStyle(.board"),
            "native macOS 27 glass buttons": allUI.contains(".buttonStyle(.glass)") && allUI.contains(".buttonStyle(.glassProminent)"),
            "native macOS 27 glass segmented tabs and popups": design.contains("control.role = .tabs")
                && design.contains("button.bezelStyle = .glass")
                && allUI.contains("NativeSegmentedControl(")
                && allUI.contains("NativeGlassPopUp("),
            "native switch and checkbox toggles": allUI.contains(".toggleStyle(.switch)") && allUI.contains(".toggleStyle(.checkbox)"),
            "native macOS 27 bordered text fields": design.contains(".textFieldStyle(.bordered)") && design.contains(".textInputBorderShape("),
            "no backdrop inside menu popover": !events.contains("BoardBackdrop()"),
            "no forced backdrop desaturation": !design.contains(".saturation(0.6)"),
            "accessibility support": design.contains("accessibilityReduceTransparency") && app.contains("accessibilityReduceMotion")
        ]
        for (name, ok) in checks where !ok { print("Failed: \(name)") }
        guard checks.values.allSatisfy({ $0 }) else { exit(1) }
        print("Window, native control, and SVG backdrop checks passed")
    }
}
