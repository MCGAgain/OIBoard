import Foundation

struct EventContest: Decodable, Identifiable, Sendable {
    let id, platform, name: String
    let start_timestamp, duration_seconds: Double
    let url: String?
    var rule_type: String?
    var start: Date { Date(timeIntervalSince1970: start_timestamp) }
    var end: Date { start.addingTimeInterval(duration_seconds) }
    var link: String? {
        guard let url, let parts = URLComponents(string: url),
              ["https", "http"].contains(parts.scheme?.lowercased()),
              parts.user == nil, parts.password == nil, parts.host?.isEmpty == false else { return nil }
        return url
    }

    static func ordered(_ items: [Self]) -> [Self] {
        var seen = Set<String>()
        return items.sorted { $0.start < $1.start }.filter { seen.insert($0.id).inserted }
    }

    static func alerts(_ items: [Self], advance: Int, now: Date) -> [Self] {
        let threshold = now.addingTimeInterval(Double(advance) * 60)
        return ordered(items).filter { $0.start > threshold }
    }
}

struct EventSchedule: Decodable, Sendable { let contests: [EventContest] }
struct EventInbox: Decodable, Sendable {
    struct Reviews: Decodable, Sendable { let due_today, due_next_3_days: Int }
    let mistakes: Reviews
    let upcoming_contests: [EventContest]
}

struct EventOverview: Decodable, Sendable {
    struct Stats: Decodable, Sendable { let today_ac, streak: Int }
    let stats: Stats
}

struct EventHistory: Decodable, Sendable {
    struct Entry: Decodable, Sendable { let problem_title, problem_id, verdict, platform: String }
    let submissions: [Entry]
}
