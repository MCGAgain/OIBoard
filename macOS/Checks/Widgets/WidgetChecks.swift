import Foundation

@main enum WidgetChecks {
    static func main() throws {
        precondition(WidgetSnapshot.decode(nil) == nil)
        precondition(WidgetSnapshot.decode(Data()) == nil)
        precondition(WidgetSnapshot.decode(Data("{}".utf8)) == nil)
        let before = try Date("2026-12-31T19:59:59Z", strategy: .iso8601)
        precondition(WidgetSnapshot.day(before) == "2026-12-31")
        precondition(WidgetSnapshot.day(before.addingTimeInterval(1)) == "2027-01-01")
        precondition(WidgetSnapshot.nextDay(before) == before.addingTimeInterval(1))
        let sample = #"{"updated":0,"stats":{"today_ac":3,"today_subs":6,"streak":9,"total_ac":51},"effort":[],"contests":[{"name":"A","start_timestamp":300,"duration_seconds":1800,"url":"private"}],"token":"private"}"#
        let snapshot = WidgetSnapshot.decode(Data(sample.utf8))!
        precondition(snapshot.activeContests(at: Date(timeIntervalSince1970: 2099)).count == 1)
        precondition(snapshot.activeContests(at: Date(timeIntervalSince1970: 2100)).isEmpty)
        let saved = try JSONEncoder().encode(snapshot)
        precondition(!String(decoding: saved, as: UTF8.self).contains("private"))
        print("Widget checks passed")
    }
}
