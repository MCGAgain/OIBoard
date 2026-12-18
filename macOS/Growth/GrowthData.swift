import Foundation
import Observation

/// A single prepared result per panel, owned by the authenticated workspace.
@MainActor @Observable final class GrowthLoad<Value: Sendable> {
    private(set) var value: Value?
    private(set) var updated: Date?
    private(set) var failed = false
    private(set) var loading = true
    var retry = 0
    private(set) var lastQuery: [String: String] = [:]
    @ObservationIgnored private var completedRetry = 0
    @ObservationIgnored private var lastRevision: Int?
    @ObservationIgnored private var generation = 0

    func fetch(revision: Int, query: [String: String] = [:], now: Date = .now,
               request: @MainActor (_ bypassSharedResponse: Bool) async throws -> Value) async {
        guard !Task.isCancelled else { return }
        if lastQuery != query {
            value = nil
            updated = nil
            lastQuery = query
        }
        let sameRound = lastRevision == revision
        if sameRound, completedRetry == retry, !failed, !loading, let updated,
           (0..<60).contains(now.timeIntervalSince(updated)) { return }

        generation += 1
        let current = generation
        loading = true
        let attempt = retry
        let bypass = sameRound && (failed || updated != nil || completedRetry != attempt)
        failed = false
        do {
            let result = try await request(bypass)
            guard !Task.isCancelled, generation == current else { return }
            value = result
            updated = now
            completedRetry = attempt
        } catch {
            guard !Task.isCancelled, generation == current else { return }
            failed = true
        }
        // A cancelled view did not consume this refresh's shared response.
        lastRevision = revision
        loading = false
    }
}

enum GrowthCalendar {
    static let beijing: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()
    static let day = Date.ISO8601FormatStyle(timeZone: beijing.timeZone).year().month().day()

    static func today(_ now: Date = .now) -> String {
        now.addingTimeInterval(-4 * 3600).formatted(day)
    }
}

struct GrowthHeat: Decodable, Sendable {
    struct Day: Decodable, Sendable {
        let date: String
        let count, unique_ac: Int
        let ac_subs: Int?
    }

    struct Grid: Sendable {
        let days: [Day]
        let offset: Int
        var thresholds: [Int] {
            let counts = days.map(\.count).filter { $0 > 0 }.sorted()
            guard counts.count >= 4 else { return [1, 3, 6] }
            let n = counts.count - 1
            let low = counts[n / 4]
            let mid = max(low + 1, counts[n / 2])
            return [low, mid, max(mid + 1, counts[3 * n / 4])]
        }

        var columns: Int { (offset + days.count + 6) / 7 }
    }

    let year: Int
    let available_years: [Int]
    let heatmap: [Day]

    var grid: Grid {
        let calendar = GrowthCalendar.beijing
        guard let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let range = calendar.range(of: .day, in: .year, for: first) else {
            return Grid(days: [], offset: 0)
        }
        let values = Dictionary(heatmap.map { ($0.date, $0) }, uniquingKeysWith: { _, last in last })
        let days = range.compactMap { ordinal -> Day? in
            guard let date = calendar.date(byAdding: .day, value: ordinal - 1, to: first) else { return nil }
            let key = date.formatted(GrowthCalendar.day)
            return values[key] ?? Day(date: key, count: 0, unique_ac: 0, ac_subs: 0)
        }
        return Grid(days: days, offset: (calendar.component(.weekday, from: first) + 5) % 7)
    }
}

struct GrowthOverview: Decodable, Sendable {
    struct Stats: Decodable, Sendable {
        struct Platform: Decodable, Sendable { let ac, total: Int }
        let total_ac, total_subs, today_ac, today_subs, streak: Int
        let today_ac_subs: Int?
        let platforms: [String: Platform]

        var rate: Double? {
            guard today_subs > 0 else { return 0 }
            return min(1, Double(today_ac_subs ?? today_ac) / Double(today_subs))
        }

        func totals(_ platform: String) -> Platform {
            let local = platform == "leetcode" ? platforms["leetcode_cn"] : nil
            return Platform(ac: (platforms[platform]?.ac ?? 0) + (local?.ac ?? 0),
                            total: (platforms[platform]?.total ?? 0) + (local?.total ?? 0))
        }
    }
    struct Code: Decodable, Sendable {
        let has_data: Bool
        let total_lines, today_lines: Int
        let today_files, c_lines, cpp_lines, java_lines: Int?
        let synced_at: String?

        func current(at now: Date) -> Bool {
            guard let synced_at, !synced_at.isEmpty else { return true }
            return synced_at.hasPrefix(now.formatted(GrowthCalendar.day))
        }
    }
    struct Effort: Decodable, Equatable, Sendable {
        let date: String
        let total_subs, unique_ac: Int
        // Includes repeated AC submissions; the API reports distinct problems.
        var other: Int { max(0, total_subs - unique_ac) }
    }
    struct DailyBucket: Identifiable, Equatable, Sendable {
        let id: String
        let date: Date
        let dateString: String
        let totalSubs: Int
        let uniqueAC: Int
        let other: Int
    }
    struct WeeklyBucket: Identifiable, Equatable, Sendable {
        let id: String
        let weekStart: Date
        let label: String
        let totalSubs: Int
        let uniqueAC: Int
        let other: Int
    }
    struct Health: Decodable, Sendable {
        let platform, status: String
        let rating, last_checked_at: String?
        var needsAttention: Bool { status == "error" || status == "warning" }
    }
    struct Point: Decodable, Sendable {
        let date: String
        let ac: Int
        let new_ac: Int?
    }
    struct Sample: Identifiable, Equatable, Sendable {
        var id: String { date }
        let date: String
        let ac, new_ac: Int
        let smooth: Double
    }

    let daily_effort: [Effort]?
    let last_sync_time: String?
    let platforms_status: [Health]?
    var issues: [Health] { platforms_status?.filter(\.needsAttention) ?? [] }
    let stats: Stats
    let local_code: Code?
    let climbing_curve: [Point]

    var curve: [Sample] {
        let byDate = Dictionary(climbing_curve.map { ($0.date, $0) }, uniquingKeysWith: { _, last in last })
        let format = GrowthCalendar.day
        let calendar = GrowthCalendar.beijing
        guard let first = byDate.keys.min(), let last = byDate.keys.max(),
              let start = try? format.parse(first), let end = try? format.parse(last),
              let interval = calendar.dateComponents([.day], from: start, to: end).day,
              (0...366).contains(interval) else { return [] }

        var cumulative = 0
        var daily: [Point] = []
        for index in 0...interval {
            guard let key = calendar.date(byAdding: .day, value: index, to: start)?.formatted(format) else { continue }
            // Server counts are already distinct per platform/problem; never sum daily solves.
            cumulative = min(stats.total_ac, byDate[key]?.ac ?? cumulative)
            if index == interval { cumulative = stats.total_ac }
            daily.append(Point(date: key, ac: cumulative, new_ac: byDate[key]?.new_ac))
        }

        // Match the web Gaussian kernel, retaining exact endpoints and untouched inspection values.
        let weights = (-4...4).map { exp(-Double($0 * $0) / 8) }
        let sum = weights.reduce(0, +)
        return daily.enumerated().map { index, point in
            var display = Double(point.ac)
            if index > 0, index < daily.count - 1 {
                display = 0
                for (i, weight) in weights.enumerated() {
                    let neighbor = min(max(0, index + i - 4), daily.count - 1)
                    display += weight * Double(daily[neighbor].ac) / sum
                }
            }
            return Sample(date: point.date, ac: point.ac, new_ac: point.new_ac ?? 0, smooth: display)
        }
    }
}

struct GrowthTags: Decodable, Sendable {
    struct Tag: Decodable, Sendable {
        let tag: String
        let ac_count, total_count: Int
    }
    let tags: [Tag]
}

/// Project once per response, never while a window is being resized.
struct PreparedHeat: Decodable, Sendable {
    let year: Int
    let available_years: [Int]
    let grid: GrowthHeat.Grid
    init(_ raw: GrowthHeat) {
        year = raw.year
        available_years = raw.available_years
        grid = raw.grid
    }
    init(from decoder: Decoder) throws { self.init(try GrowthHeat(from: decoder)) }
}

struct PreparedOverview: Decodable, Sendable {
    let data: GrowthOverview
    let curve: [GrowthOverview.Sample]
    let dailyBuckets: [GrowthOverview.DailyBucket]
    let weeklyBuckets: [GrowthOverview.WeeklyBucket]

    init(_ raw: GrowthOverview) {
        data = raw
        curve = raw.curve
        let calendar = GrowthCalendar.beijing
        let format = GrowthCalendar.day

        var parsed: [GrowthOverview.DailyBucket] = []
        parsed.reserveCapacity(raw.daily_effort?.count ?? 0)
        for item in raw.daily_effort ?? [] where item.total_subs > 0 {
            guard let date = try? format.parse(item.date) else { continue }
            parsed.append(.init(
                id: item.date,
                date: date,
                dateString: item.date,
                totalSubs: item.total_subs,
                uniqueAC: item.unique_ac,
                other: item.other
            ))
        }
        parsed.sort { $0.date < $1.date }
        dailyBuckets = parsed

        var weekMap: [Date: (total: Int, ac: Int, other: Int)] = [:]
        for bucket in parsed {
            let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: bucket.date)
            let start = calendar.date(from: comps) ?? bucket.date
            var acc = weekMap[start] ?? (0, 0, 0)
            acc.total += bucket.totalSubs
            acc.ac += bucket.uniqueAC
            acc.other += bucket.other
            weekMap[start] = acc
        }
        weeklyBuckets = weekMap.keys.sorted().map { start in
            let acc = weekMap[start]!
            let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            let startStr = String(start.formatted(format).suffix(5))
            let endStr = String(end.formatted(format).suffix(5))
            return .init(
                id: start.formatted(format),
                weekStart: start,
                label: "\(startStr) – \(endStr)",
                totalSubs: acc.total,
                uniqueAC: acc.ac,
                other: acc.other
            )
        }
    }
    init(from decoder: Decoder) throws { self.init(try GrowthOverview(from: decoder)) }
}
