import Foundation

struct Ack: Decodable, Sendable {}

enum ServiceError: LocalizedError {
    case invalidAddress, expired, message(String)
    var errorDescription: String? {
        switch self {
        case .invalidAddress: "请输入有效的 HTTPS 服务地址"
        case .expired: "登录已过期，请重新登录"
        case .message(let text): text
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct API: Sendable {
    let server: String
    private let token: String?
    private let expired: @Sendable () async -> Void
    private let client: URLSession
    private static let overviewPath = "/api/stats/overview"
    private var overview: (started: Date, response: Task<Data, Error>)?

    init(server: String, token: String? = nil, configuration config: URLSessionConfiguration = .ephemeral,
         expired: @escaping @Sendable () async -> Void = {}) {
        self.server = server
        self.token = token
        self.expired = expired
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 150
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        client = URLSession(configuration: config)
    }

    func logoutTransport() -> API { API(server: server, token: token) }

    // Each refresh owns one transport result. Consumers decode independently:
    // a missing chart field must not invalidate the menu or widget.
    func nextRefresh() -> API {
        overview?.response.cancel()
        var next = self
        next.overview = (.now, Task {
            try Task.checkCancellation()
            return try await responseData(request(Self.overviewPath))
        })
        return next
    }

    func cancel() {
        overview?.response.cancel()
        client.invalidateAndCancel()
    }

    static func normalized(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        return parts.url?.absoluteString
    }

    func request(_ path: String, query: [String: String] = [:]) throws -> URLRequest {
        guard let base = Self.normalized(server), path.hasPrefix("/api/"),
              var parts = URLComponents(string: base + path) else { throw ServiceError.invalidAddress }
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw ServiceError.invalidAddress }
        var req = URLRequest(url: url)
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return req
    }

    func get<T: Decodable & Sendable>(_ path: String, query: [String:String] = [:], fresh: Bool = false) async throws -> T {
        try Task.checkCancellation()
        if !fresh, path == Self.overviewPath, query.isEmpty, let overview,
           (0..<60).contains(Date.now.timeIntervalSince(overview.started)) {
            let data = try await overview.response.value
            try Task.checkCancellation()
            guard !overview.response.isCancelled else { throw CancellationError() }
            return try JSONDecoder().decode(T.self, from: data)
        }
        return try await perform(request(path, query: query))
    }

    func send<B: Encodable & Sendable, T: Decodable & Sendable>(_ path: String, method: String = "POST", body: B) async throws -> T {
        var req = try request(path)
        req.httpMethod = method
        if path.hasSuffix("/sync") { req.timeoutInterval = 120 }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await perform(req)
    }

    private struct Failure: Decodable { let detail: String }

    private func perform<T: Decodable & Sendable>(_ req: URLRequest) async throws -> T {
        let data = try await responseData(req)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func responseData(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await client.data(for: req, delegate: NoRedirect())
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, token != nil { await expired(); throw ServiceError.expired }
        guard (200..<300).contains(status) else {
            let reason = try? JSONDecoder().decode(Failure.self, from: data)
            throw ServiceError.message(reason?.detail ?? "服务器请求失败（\(status)），请检查服务地址和输入内容。")
        }
        return data.isEmpty ? Data("{}".utf8) : data
    }
}
