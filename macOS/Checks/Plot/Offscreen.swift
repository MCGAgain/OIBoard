import SwiftUI

@Observable final class Session {
    func showSubmissions(date: String, platform: String) {}
}

@main struct OffscreenCheck {
    @MainActor static func main() {
        let dates = GrowthHeat(year: 2024, available_years: [], heatmap: []).grid.days.map(\.date)
        let samples = dates.enumerated().map { index, date in
            GrowthOverview.Sample(date: date, ac: index / 2, new_ac: index % 2, smooth: Double(index) / 2)
        }
        let heat = GrowthHeat(year: 2024, available_years: [], heatmap: dates.enumerated().map {
            .init(date: $0.element, count: $0.offset % 15, unique_ac: 1, ac_subs: 2)
        }).grid
        let view = InsightRow {
            GrowthMap(grid: heat, platform: "all", height: 224)
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(18).background(.white)
            GrowthCurve(samples: samples, total: 182)
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(18).background(.white)
        }.environment(Session()).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var times: [Double] = []
        for i in 0...60 {
            let width = 1000 + 10 * i
            let start = DispatchTime.now().uptimeNanoseconds
            renderer.proposedSize = ProposedViewSize(width: CGFloat(width), height: nil)
            guard let image = renderer.cgImage else { fatalError("Unable to render") }
            if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
            precondition(image.width == width && image.height >= 360)
            if i == 47 {
                let rep = NSBitmapImageRep(cgImage: image)
                try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/panels.png"))
            }
        }
        times.sort()
        print(String(format: "60 offscreen renders, median %.2f ms, p95 %.2f ms", times[29], times[56]))
    }
}