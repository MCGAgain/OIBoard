import SwiftUI
enum Page { case mistakes }
enum RecordReport { case mistakes, submissions, keys }
struct MistakeSeed: Equatable { let platform, problemID, title, url: String }
@Observable @MainActor final class Session {
 var page = Page.mistakes
 var mistakeEditor = MistakeEditor()
 var dirty: Bool { mistakeEditor.dirty }
 var savingMistake: Bool { mistakeEditor.saving }
 var dueOnly = false
 var revision = 0
 func report(_ area: RecordReport, failed: Bool, revision: Int = 0) {}
 var mistakeSeed: MistakeSeed?
 var submissionFilter: (date: String, platform: String)?
 let api = API(server: "")
 func refresh() {}
 func showSubmissions(date: String, platform: String) {}
 func showMistake(platform:String, problemID:String, title:String, url:String) {}
}
