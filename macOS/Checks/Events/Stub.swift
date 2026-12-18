import SwiftUI
@Observable @MainActor final class Session {
    enum Page { case growth, contests, submissions }
    var username = ""
    var signedIn = false
    let filters = WorkspaceFilters()
    func openPage(_ page: Page) {}
    func showDue() {}
    func openContest(_ link: String) {}
    func refresh() {}
}
struct API: Sendable {
    func get<T: Decodable & Sendable>(_ path: String, query: [String:String]) async throws -> T { throw CancellationError() }
}
