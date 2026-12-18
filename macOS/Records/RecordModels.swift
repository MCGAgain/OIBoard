import Foundation

struct RecordQuery: Hashable {
    var platform = "all"
    var date = ""
    var verdict = "all"
    var search = ""
    var page = 1

    var parameters: [String: String] {
        ["paged": "1", "offset": String((page - 1) * 50), "limit": "50",
         "platform": platform, "start_date": date, "end_date": date,
         "verdict": verdict, "search": search.trimmingCharacters(in: .whitespaces)]
    }
}

struct RecordDraft: Codable, Equatable {
    var id: Int?
    var platform = "luogu"
    var problem_id = ""
    var problem_title = ""
    var problem_url = ""
    var key_point = ""
    var notes = ""
    var tagText = ""
    var difficulty = ""

    var key: String { platform + ":" + problem_id.trimmingCharacters(in: .whitespacesAndNewlines) }

    var tags: [String] {
        tagText.split { ",，、".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

enum RecordBlock: Equatable {
    case text(String), code(String, String)

    static func parse(_ source: String) -> [Self] {
        var blocks = [Self]()
        var fence = ""
        var language = ""
        var lines = [String]()
        for line in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !fence.isEmpty {
                if trimmed.hasPrefix(fence), trimmed.allSatisfy({ $0 == fence.first }) {
                    blocks.append(.code(language, lines.joined(separator: "\n")))
                    lines.removeAll()
                    fence = ""
                } else {
                    lines.append(line)
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix { $0 == trimmed.first })
                language = trimmed.dropFirst(fence.count).split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            } else {
                blocks.append(.text(line))
            }
        }
        if !fence.isEmpty { blocks.append(.code(language, lines.joined(separator: "\n"))) }
        return blocks
    }
}
