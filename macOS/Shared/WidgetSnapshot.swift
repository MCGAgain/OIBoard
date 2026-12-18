import Foundation

/// Only these fields may cross the app-group boundary.
struct WidgetSnapshot: Codable, Sendable {
    static let kind = "OIBoard.Progress"
    static var file: URL? {
        #if LOCAL_ONLY
        nil
        #else
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.oiboard.mac")?
            .appendingPathComponent("widget-v1.json")
        #endif
    }

    struct Stats: Codable, Sendable {
        let today_ac, today_subs, streak, total_ac: Int
    }
    struct Effort: Codable, Sendable {
        let date: String
        let total_subs: Int
    }
    struct Contest: Codable, Sendable {
        let name: String
        let start_timestamp, duration_seconds: TimeInterval
        var start: Date { Date(timeIntervalSince1970: start_timestamp) }
        var end: Date { start.addingTimeInterval(duration_seconds) }
    }

    let updated: Date
    let stats: Stats
    let effort: [Effort]
    let contests: [Contest]?

    static func decode(_ data: Data?) -> Self? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    // 04:00 Beijing = 00:00 UTC+4. Use this fixed calendar for training days only.
    static let trainingZone = TimeZone(secondsFromGMT: 4 * 3600)!
    static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: trainingZone).year().month().day())
    }

    static func nextDay(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = trainingZone
        return calendar.startOfDay(for: date).addingTimeInterval(86400)
    }

    func activeContests(at date: Date) -> [Contest] {
        Array((contests ?? []).lazy.filter { $0.end > date }.prefix(3))
    }
}
