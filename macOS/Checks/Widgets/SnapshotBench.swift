import Foundation

@main enum SnapshotBench {
    static func main() throws {
        let sample = WidgetSnapshot(updated: .now, stats: .init(today_ac: 6, today_subs: 8, streak: 12, total_ac: 987),
            effort: (0..<112).map { .init(date: WidgetSnapshot.day(Date.now.addingTimeInterval(-86400 * Double($0))), total_subs: $0) },
            contests: (1...12).map { .init(name: "Algorithm Contest \($0)", start_timestamp: 1800000000, duration_seconds: 7200) })
        let file = URL.temporaryDirectory.appendingPathComponent("oiboard-bench-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var times = [Duration]()
        for _ in 0..<60 {
            let elapsed = try ContinuousClock().measure {
                try JSONEncoder().encode(sample).write(to: file, options: .atomic)
            }
            times.append(elapsed)
        }
        let data = try Data(contentsOf: file)
        guard WidgetSnapshot.decode(data)?.effort.count == 112 else { throw CocoaError(.coderReadCorrupt) }
        times.sort()
        print("Widget encoding + atomic write (\(data.count) bytes): median \(times[30]), P95 \(times[56])")
    }
}
