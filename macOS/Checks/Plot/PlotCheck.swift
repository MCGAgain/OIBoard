// Run with GrowthData.swift and GrowthCharts.swift, without the app or network.
import SwiftUI

@Observable final class Session {
    func showSubmissions(date: String, platform: String) {}
}

@main enum PlotCheck {
    static func main() {
        for width: CGFloat in [1000, 1001, 1280, 1472, 2000, 2560] {
            let panel = InsightRow.panelWidth(width)
            precondition(panel * 2 + InsightRow.spacing == width)
        }
        for year in [2012, 2023, 2024, 2025] {
            let grid = GrowthHeat(year: year, available_years: [], heatmap: []).grid
            for width: CGFloat in [160, 375, 640.5, 900, 1440, 2560] {
                for height: CGFloat in [64, 166, 224, 480] {
                    let layout = GrowthMapGeometry(width: width, maxHeight: height, columns: grid.columns)
                    let bounds = layout.bounds
                    precondition(abs(bounds.midX - (width + 25) / 2) < 0.001)
                    precondition(bounds.maxY <= height + 0.001)
                    precondition(abs(bounds.width + 25 - width) < 0.001 || abs(bounds.maxY - height) < 0.001)
                    for slot in 0..<(grid.columns * 7) {
                        let rect = layout.cell(slot)
                        precondition(rect.width > 0 && abs(rect.width - rect.height) < 0.001)
                        precondition(bounds.contains(rect))
                        let index = slot - grid.offset
                        let expected = grid.days.indices.contains(index) ? index : nil
                        precondition(layout.hit(CGPoint(x: rect.midX, y: rect.midY), grid: grid) == expected)
                        let gap = CGPoint(x: rect.midX, y: rect.midY - layout.pitch / 2)
                        precondition(layout.hit(gap, grid: grid) == nil)
                    }
                    for x in [bounds.minX - 1, bounds.maxX + 1] {
                        precondition(layout.hit(CGPoint(x: x, y: bounds.midY), grid: grid) == nil)
                    }
                    for y in [bounds.minY - 1, bounds.maxY + 1] {
                        precondition(layout.hit(CGPoint(x: bounds.midX, y: y), grid: grid) == nil)
                    }
                }
            }
            let tiny = GrowthMapGeometry(width: 0, maxHeight: 0, columns: grid.columns)
            precondition(tiny.hit(.zero, grid: grid) == nil)
            print("Square cells, boundaries and hit targets passed: \(year)")
        }
    }
}
