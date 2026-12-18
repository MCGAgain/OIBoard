import Foundation

@main struct ResizeBench {
    @inline(never) static func inspectFrame(_ grid: GrowthHeat.Grid, _ samples: [GrowthOverview.Sample], _ index: Int) -> Int {
        grid.days[index % grid.days.count].count + Int(samples[index % samples.count].smooth)
    }
    static func main() throws {
        let calendar = GrowthCalendar.beijing
        let start = calendar.date(from: DateComponents(year: 2024, month: 1, day: 1))!
        let dates = (0..<366).map { calendar.date(byAdding: .day, value: $0, to: start)!.formatted(GrowthCalendar.day) }
        let heat = GrowthHeat(year: 2024, available_years: [2024], heatmap: dates.enumerated().map {
            .init(date: $0.element, count: $0.offset % 12, unique_ac: 1, ac_subs: 2)
        })
        let rows: [[String:Any]] = dates.enumerated().map { ["date": $0.element, "ac": $0.offset * 2] }
        let stats: [String:Any] = ["total_ac":730, "total_subs":2000, "today_ac":2, "today_subs":4, "streak":66, "platforms":[:]]
        let raw = try JSONSerialization.data(withJSONObject: ["climbing_curve": rows, "stats":stats])
        let overview = try JSONDecoder().decode(GrowthOverview.self, from: raw)
        var checksums: [Int] = []
        for cached in [false, true] {
            var total = 0
            let elapsed = ContinuousClock().measure {
                #if CACHED
                let prepared = cached ? (PreparedHeat(heat), PreparedOverview(overview)) : nil
                #endif
                for i in 0..<240 {
                    #if CACHED
                    if let prepared { total += inspectFrame(prepared.0.grid, prepared.1.curve, i); continue }
                    #endif
                    total += inspectFrame(heat.grid, overview.curve, i)
                }
            }
            print(cached ? "cached" : "baseline", elapsed, "checksum", total)
            checksums.append(total)
            #if !CACHED
            break
            #endif
        }
        precondition(Set(checksums).count == 1)
    }
}