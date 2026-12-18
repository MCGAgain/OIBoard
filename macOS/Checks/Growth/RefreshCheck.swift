import Foundation
import Synchronization

private final class Fixture: URLProtocol, @unchecked Sendable {
    static let paths = Mutex<[String]>([])
    static let status = Mutex(200)
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        Self.paths.withLock { $0.append(url.path + (url.query.map { "?" + $0 } ?? "")) }
        let json = #"""
        {"stats":{"today_ac":2,"today_subs":3,"total_ac":7,"total_subs":11,"platforms":{},"streak":4},
         "climbing_curve":[{"date":"2026-01-02","ac":7}],"daily_effort":[],"tags":[],
         "year":2026,"heatmap":[],"available_years":[2026]}
        """#
        let response = HTTPURLResponse(url: url, statusCode: Self.status.withLock { $0 }, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum RefreshCheck {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let api = API(server: "https://fixture.invalid", configuration: config).nextRefresh()
        defer { api.cancel() }
        let path = "/api/stats/overview"
        async let events: EventOverview = api.get(path)
        async let widget: WidgetOverview = api.get(path)
        let (e, w) = try await (events, widget)
        let growth = GrowthLoad<PreparedOverview>()
        let start = Date.now
        func visit(_ round: API, _ revision: Int, after seconds: Double = 0) async {
            await growth.fetch(revision: revision, now: start.addingTimeInterval(seconds)) { bypass in
                try await round.get(path, fresh: bypass)
            }
        }
        await visit(api, 1)
        await visit(api, 1, after: 59)
        precondition(e.stats.today_ac == 2 && w.stats.streak == 4 && growth.value?.curve.last?.ac == 7)
        let paths = Fixture.paths.withLock { $0 }
        guard paths == [path] else { print("Expected one overview request, got", paths); exit(1) }
        await visit(api, 1, after: 60)
        precondition(Fixture.paths.withLock { $0.count } == 2)

        Fixture.status.withLock { $0 = 503 }
        let second = api.nextRefresh()
        await visit(second, 2, after: 61)
        let failed: EventOverview? = try? await second.get(path)
        precondition(failed == nil && growth.failed && growth.value?.curve.last?.ac == 7)
        precondition(Fixture.paths.withLock { $0.count } == 3)
        Fixture.status.withLock { $0 = 200 }
        growth.retry += 1
        await visit(second, 2, after: 62)
        precondition(!growth.failed && Fixture.paths.withLock { $0.count } == 4)
        let third = second.nextRefresh()
        await visit(third, 3, after: 63)
        let _: EventOverview = try await third.get(path)
        precondition(Fixture.paths.withLock { $0.count } == 5)

        let heat = GrowthLoad<PreparedHeat>()
        for platform in ["all", "all", "luogu"] {
            let query = ["platform": platform, "year": "2026"]
            await heat.fetch(revision: 3, query: query) { _ in
                try await third.get("/api/stats/heatmap", query: query)
            }
        }
        precondition(heat.value?.grid.days.count == 365)
        precondition(Fixture.paths.withLock { $0.dropFirst(5) } == [
            "/api/stats/heatmap?platform=all&year=2026", "/api/stats/heatmap?platform=luogu&year=2026"
        ])
        await heat.fetch(revision: 3, query: ["year": "2025"]) { _ in throw URLError(.timedOut) }
        precondition(heat.failed && heat.value == nil && heat.updated == nil)

        // A disappearing view must not consume the next revision or force
        // a second network request when the new view joins that same round.
        let fourth = third.nextRefresh()
        let _: EventOverview = try await fourth.get(path)
        let interrupted = Task {
            await growth.fetch(revision: 4) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            }
        }
        await interrupted.value
        await visit(fourth, 4, after: 64)
        guard Fixture.paths.withLock({ $0.count }) == 8 else {
            print("A cancelled view re-requested a shared overview")
            exit(1)
        }

        // A new transport for the same host must never see a prior user's data.
        fourth.cancel()
        Fixture.status.withLock { $0 = 503 }
        let other = API(server: "https://fixture.invalid", configuration: config).nextRefresh()
        defer { other.cancel() }
        let isolated: EventOverview? = try? await other.get(path)
        precondition(isolated == nil && Fixture.paths.withLock { $0.count } == 9)
        print("Refresh: shared overview, independent decoding, cache TTL, revisions, retry and query isolation passed")
    }
}
