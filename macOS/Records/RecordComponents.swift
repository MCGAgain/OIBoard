import SwiftUI

enum RecordSite {
    static let names = ["luogu": "洛谷", "codeforces": "Codeforces", "atcoder": "AtCoder",
                        "acwing": "AcWing", "leetcode": "力扣", "leetcode_cn": "力扣中国"]

    static func web(_ value: String) -> URL? {
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased()),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func link(_ platform: String, _ problem: String) -> URL? {
        guard !problem.isEmpty else { return nil }
        var id = problem
        if id.lowercased().hasPrefix(platform.lowercased() + "-") { id.removeFirst(platform.count + 1) }
        switch platform {
        case "luogu": return web("https://www.luogu.com.cn/problem/\(id)")
        case "codeforces", "cf":
            let contest = id.prefix(while: { $0.isNumber })
            let index = id.dropFirst(contest.count).drop(while: { " -/_".contains($0) })
            guard !contest.isEmpty, !index.isEmpty else { return nil }
            return web("https://codeforces.com/problemset/problem/\(contest)/\(index)")
        case "acwing": return web("https://www.acwing.com/problem/content/\(id)/")
        case "atcoder":
            guard let split = id.lastIndex(of: "_") else { return nil }
            let contest = id[..<split].replacingOccurrences(of: "_", with: "-")
            return web("https://atcoder.jp/contests/\(contest)/tasks/\(id)")
        case "leetcode", "leetcode_cn": return web("https://leetcode.cn/problems/\(id)/")
        default: return nil
        }
    }
}

struct RecordPlatform: View {
    @Binding var selection: String
    var all = true
    var body: some View {
        let platforms = RecordSite.names.keys.sorted().filter { !all || $0 != "leetcode_cn" }
        NativeGlassPopUp(title: "平台", options: (all ? ["all"] : []) + platforms, selection: $selection) {
            $0 == "all" ? "全部平台" : RecordSite.names[$0] ?? $0
        }
        .fixedSize()
    }
}

struct RecordPaging: View {
    @Binding var page: Int
    let total: Int
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 8) {
                Button("上一页", systemImage: "chevron.left") { page -= 1 }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .disabled(page <= 1)
                Text("\(page) / \(max(1, (total + 49) / 50))").monospacedDigit()
                Button("下一页", systemImage: "chevron.right") { page += 1 }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .disabled(page * 50 >= total)
            }
            .controlSize(.small)
        }
    }
}

struct RecordStatus: View {
    let loading: Bool
    let failure: String?
    let timestamp: Date?
    let retry: () -> Void
    var body: some View {
        HStack {
            if loading { ProgressView().controlSize(.small) }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(2).help(failure)
                Button("重试", action: retry)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            Spacer()
            if let timestamp {
                Text("更新于 \(timestamp.formatted(date: .abbreviated, time: .shortened))")
            }
        }.font(.callout).foregroundStyle(.secondary)
    }
}
