import Foundation

@main struct RefreshCheck {
    @MainActor static func main() {
        var growth = PageRefresh(.growth, revision: 8)
        growth.report(.overview, failed: false, revision: 8)
        growth.report(.tags, failed: true, revision: 8)
        growth.report(.heat, failed: false, revision: 7)
        growth.report(.contests, failed: false, revision: 8)
        precondition(growth.pending)
        growth.report(.heat, failed: false, revision: 8)
        precondition(!growth.pending && growth.failed)
        var submissions = PageRefresh(.submissions, revision: 9)
        submissions.report(.submissions, failed: false, revision: 9)
        precondition(submissions.pending)
        submissions.report(.keys, failed: false, revision: 9)
        precondition(!submissions.pending && !submissions.failed)

        let filters = WorkspaceFilters()
        filters.contestPhase = .upcoming
        filters.contestSearch = "ABC"
        filters.submissionPlatform = "codeforces"
        filters.submissionPage = 3
        filters.mistakeStatus = "due"
        filters.mistakePage = 2
        precondition(filters.contestPhase == .upcoming && filters.submissionPage == 3 && filters.mistakeStatus == "due")
        filters.reset()
        precondition(filters.contestPhase == .all && filters.contestSearch.isEmpty)
        precondition(filters.submissionPlatform == "all" && filters.submissionPage == 1)
        precondition(filters.mistakeStatus == "all" && filters.mistakePage == 1)
        print("Page refresh isolation and workspace filter persistence passed")
    }
}
