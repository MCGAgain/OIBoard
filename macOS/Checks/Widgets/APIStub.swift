import Foundation

// Offline type-check only. Not part of either target.
struct API: Sendable {
    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        throw URLError(.notConnectedToInternet)
    }
}
