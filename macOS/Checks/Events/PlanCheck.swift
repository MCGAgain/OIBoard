import Foundation

@main enum PlanCheck {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ key: String, _ seconds: Double) -> EventContest {
            EventContest(id: key, platform: "atcoder", name: key, start_timestamp: now.timeIntervalSince1970 + seconds, duration_seconds: 3600, url: "https://atcoder.jp")
        }
        let items = [event("late", 7200), event("expired", -10), event("soon", 1800), event("ok", 3600), event("ok", 3600)]
        let plan = EventContest.alerts(items, advance: 30, now: now)
        precondition(plan.map(\.id) == ["ok", "late"])
        precondition(EventContest.alerts([], advance: 30, now: now).isEmpty)
        precondition(EventContest.alerts(items, advance: 5, now: now).first?.id == "soon")
        print("Events: expiry, ordering, duplicate and lead time checks passed")
    }
}
