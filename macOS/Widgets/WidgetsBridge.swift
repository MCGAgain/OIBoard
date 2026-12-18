import Foundation
import WidgetKit
import OSLog

struct WidgetOverview: Decodable, Sendable {
    let stats: WidgetSnapshot.Stats
    let daily_effort: [WidgetSnapshot.Effort]
}

private struct WidgetSchedule: Decodable, Sendable {
    let contests: [WidgetSnapshot.Contest]
}

extension WidgetSnapshot {
    @MainActor private static var generation = UUID()
    private static let log = Logger(subsystem: "com.oiboard.mac", category: "Widgets")

    @MainActor static func update(api: API) async {
        guard !Task.isCancelled, let file else { return }
        let request = UUID()
        generation = request
        let started = Date.now
        async let schedule: WidgetSchedule? = try? api.get("/api/contests", query: ["limit": "12"])
        do {
            let overview: WidgetOverview = try await api.get("/api/stats/overview")
            let contests = await schedule?.contests
            // Nothing may suspend between validation and atomic replacement.
            guard generation == request, !Task.isCancelled else { return }
            let snapshot = Self(updated: started, stats: overview.stats,
                                effort: Array(overview.daily_effort.suffix(112)), contests: contests)
            try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        } catch {
            if !Task.isCancelled { log.error("小组件更新失败，保留上次快照") }
        }
    }

    @MainActor static func clear() {
        generation = UUID()
        if let file {
            do { try FileManager.default.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile { }
            catch { log.error("无法删除小组件快照") }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
