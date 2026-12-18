import Foundation
@main struct Smoke {
    static func main() throws {
        for bad in ["http://example.org", "https://name:pw@example.org", "https://example.org?x=1", "https://example.org#abc", ""] {
            precondition(API.normalized(bad) == nil)
        }
        let base = API.normalized(" https://example.org/board/ ")!
        precondition(base == "https://example.org/board")
        let req = try API(server: base, token: "test").request("/api/stats/submissions", query: ["search":"图 & 树+1"])
        precondition(req.url?.path == "/board/api/stats/submissions")
        precondition(req.url!.absoluteString.contains("%2B"))
        precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer test")
        let other = try API(server: "https://other.invalid").request("/api/auth/captcha")
        precondition(other.value(forHTTPHeaderField: "Authorization") == nil)
        print("Core checks passed")
    }
}