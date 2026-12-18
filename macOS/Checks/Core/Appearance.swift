import SwiftUI

@main struct AppearanceCheck {
    @MainActor static func main() async throws {
        let id = "OIBoardCheck-" + UUID().uuidString
        let folder = URL.temporaryDirectory.appending(path: id)
        guard let defaults = UserDefaults(suiteName: id) else { fatalError("No isolated defaults") }
        defer { defaults.removePersistentDomain(forName: id) }
        func restore() -> BoardAppearance { BoardAppearance(defaults: defaults, directory: folder) }
        let settings = restore()
        precondition(settings.mode.scheme == nil && settings.accent == nil && settings.showPlatformIssueBanner)
        settings.mode = .dark
        settings.color = BoardAppearance.color(0x237EDB)
        settings.showPlatformIssueBanner = false
        let input = URL(filePath: "../static/favicon.png")
        try await settings.install(input)
        let saved = restore()
        precondition(saved.mode.scheme == .dark && saved.rgb == 0x237EDB && !saved.showPlatformIssueBanner)
        saved.showPlatformIssueBanner = true
        precondition(restore().showPlatformIssueBanner)
        precondition(saved.wallpaper != nil && saved.wallpaper?.width == settings.wallpaper?.width)
        do {
            try await saved.install(URL(filePath: "Core/App.swift"))
            fatalError("Invalid wallpaper accepted")
        } catch { precondition(restore().wallpaper != nil) }
        try saved.resetWallpaper()
        precondition(restore().wallpaper == nil)
        try FileManager.default.removeItem(at: folder)
        print("Appearance persistence, invalid input and reset passed")
    }
}
