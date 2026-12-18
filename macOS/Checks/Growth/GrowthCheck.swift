import Foundation

@main enum GrowthCheck {
    static func main() throws {
        let midnight = try Date("2026-12-31T20:00:00Z", strategy: .iso8601)
        precondition(GrowthCalendar.today(midnight.addingTimeInterval(-1)) == "2026-12-31")
        precondition(GrowthCalendar.today(midnight) == "2027-01-01")

        let empty = try JSONDecoder().decode(GrowthHeat.self, from: Data(#"{"year":2024,"available_years":[],"heatmap":[]}"#.utf8))
        let grid = empty.grid
        precondition(grid.days.count == 366 && grid.days.allSatisfy { $0.count == 0 })
        precondition(grid.offset == 0 && grid.days[59].date == "2024-02-29")
        let full = GrowthHeat(year: 2012, available_years: [2012], heatmap: [
            .init(date: "2012-12-31", count: 5, unique_ac: 1, ac_subs: 3)
        ]).grid
        precondition(full.offset == 6 && full.columns == 54 && full.days.last?.count == 5)

        precondition(full.thresholds == [1, 3, 6])
        let active = GrowthHeat.Grid(days: [2, 4, 6, 8, 10].map {
            GrowthHeat.Day(date: "", count: $0, unique_ac: 1, ac_subs: nil)
        }, offset: 0)
        precondition(active.thresholds == [4, 6, 8])

        let json = #"""
        {"stats":{"total_ac":8,"total_subs":34,"today_subs":4,"today_ac":1,"today_ac_subs":3,"streak":1,"platforms":{}},
         "climbing_curve":[{"date":"2027-01-02","ac":7,"new_ac":3},{"date":"2026-12-31","ac":5,"new_ac":0}]}
        """#
        let data = try JSONDecoder().decode(GrowthOverview.self, from: Data(json.utf8))
        precondition(data.stats.rate == 0.75)
        let curve = data.curve
        precondition(curve.map(\.ac) == [5, 5, 8])
        precondition(curve[1].date == "2027-01-01" && curve[1].new_ac == 0)
        precondition(curve.first?.smooth == 5 && curve.last?.smooth == 8)
        precondition((5...8).contains(curve[1].smooth))
        let details = #"""
        {"stats":{"total_ac":5,"total_subs":9,"today_subs":4,"today_ac":1,"streak":1,
         "platforms":{"leetcode":{"ac":3,"total":4},"leetcode_cn":{"ac":2,"total":5}}},
         "climbing_curve":[],"daily_effort":[{"date":"2026-12-12","total_subs":10,"unique_ac":3}],
         "platforms_status":[{"platform":"leetcode","status":"warning"}],"last_sync_time":"2026-12-12 10:00",
         "local_code":{"has_data":true,"total_lines":450,"today_lines":12,"today_files":3,"synced_at":"2026-12-31 19:00:00"}}
        """#
        let report = try JSONDecoder().decode(GrowthOverview.self, from: Data(details.utf8))
        precondition(report.stats.rate == 0.25)
        precondition(report.stats.totals("leetcode").ac == 5 && report.stats.totals("leetcode").total == 9)
        precondition(report.daily_effort?.first?.other == 7 && report.issues.count == 1)
        precondition(report.local_code?.current(at: midnight.addingTimeInterval(-5 * 3600)) == true)
        precondition(report.local_code?.current(at: midnight.addingTimeInterval(-1)) == false)
        precondition(data.issues.isEmpty && data.daily_effort == nil)
        print("Growth: calendar, heatmaps, rate fallback, curve, platforms, daily effort and stale code passed")
    }
}
