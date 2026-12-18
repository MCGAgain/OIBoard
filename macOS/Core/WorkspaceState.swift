import Foundation
import Observation

struct PageRefresh {
    enum Part { case overview, tags, heat, submissions, keys, contests, mistakes, settings }
    let revision: Int
    private var remaining: Set<Part>
    private(set) var failed = false
    var pending: Bool { !remaining.isEmpty }

    init(_ page: Page, revision: Int) {
        self.revision = revision
        remaining = switch page {
        case .growth: [.overview, .tags, .heat]
        case .submissions: [.submissions, .keys]
        case .contests: [.contests]
        case .mistakes: [.mistakes]
        case .settings: [.settings]
        }
    }

    mutating func report(_ part: Part, failed: Bool, revision: Int) {
        guard self.revision == revision, remaining.remove(part) != nil else { return }
        self.failed = self.failed || failed
    }
}

enum ContestPhase: String, CaseIterable, Identifiable {
    case all = "全部"
    case live = "进行中"
    case upcoming = "未开始"
    var id: Self { self }
}

/// Retains per-page filter state across sidebar navigation while keeping hidden pages unmounted.
@MainActor @Observable final class WorkspaceFilters {
    var contestSearch = ""
    var contestPhase = ContestPhase.all
    var contestPlatform = ""

    var submissionPlatform = "all"
    var submissionVerdict = "all"
    var submissionDate = ""
    var submissionSearch = ""
    var submissionPage = 1

    var mistakeSearch = ""
    var mistakeStatus = "all"
    var mistakePage = 1

    func reset() {
        contestSearch = ""
        contestPhase = .all
        contestPlatform = ""
        submissionPlatform = "all"
        submissionVerdict = "all"
        submissionDate = ""
        submissionSearch = ""
        submissionPage = 1
        mistakeSearch = ""
        mistakeStatus = "all"
        mistakePage = 1
    }
}

enum Page: String, CaseIterable, Identifiable {
    case growth = "成长", contests = "比赛", submissions = "提交记录", mistakes = "错题集", settings = "账号与设置"
    var id: Self { self }
    var title: String { self == .growth ? "数据总览" : rawValue }
    var symbol: String {
        switch self {
        case .growth: "chart.xyaxis.line"
        case .contests: "trophy"
        case .submissions: "list.bullet.rectangle"
        case .mistakes: "book.closed"
        case .settings: "gearshape"
        }
    }
}
