import Foundation

struct RecordNote: Decodable, Identifiable {
    let id, review_count: Int
    let platform, problem_id, problem_title, status: String
    let key_point, notes, problem_url, next_review_at, difficulty: String?
    let tags: [String]?
    let is_due: Bool?
    var mastered: Bool { status == "mastered" }
    var draft: RecordDraft {
        RecordDraft(id: id, platform: platform, problem_id: problem_id, problem_title: problem_title,
                    problem_url: problem_url ?? "", key_point: key_point ?? "", notes: notes ?? "",
                    tagText: (tags ?? []).joined(separator: ", "), difficulty: difficulty ?? "")
    }
}

/// Session owns this value even when SwiftUI destroys the mistakes page.
struct MistakeEditor {
    private(set) var selected: RecordNote?
    private(set) var note = RecordDraft()
    private var baseline: RecordDraft?
    private(set) var editing = false
    private enum SaveState { case idle, pending(UUID), failed(String), saved }
    private var state = SaveState.idle

    var dirty: Bool { editing && note != baseline }
    var saving: Bool { if case .pending = state { true } else { false } }
    var saved: Bool { if case .saved = state { true } else { false } }
    var saveError: String? { if case .failed(let error) = state { error } else { nil } }

    mutating func open(_ item: RecordNote?, draft: RecordDraft? = nil) {
        selected = item
        note = draft ?? item?.draft ?? RecordDraft()
        baseline = draft != nil && !note.problem_id.isEmpty ? nil : note
        editing = item != nil || draft != nil
        state = .idle
    }

    mutating func edit(_ value: RecordDraft) {
        guard value != note else { return }
        note = value
        state = .idle
    }

    mutating func refresh(_ item: RecordNote) {
        guard item.id == note.id, !dirty, !saving else { return }
        selected = item
        note = item.draft
        baseline = note
    }

    // The paginated list is recreated on return. A clean selection outside
    // that page could otherwise remain editable without ever being refreshed.
    mutating func leavePage() {
        if !dirty && !saving { self = MistakeEditor() }
    }

    mutating func resetSession() {
        if dirty { state = .idle } else { self = MistakeEditor() }
    }

    mutating func beginSave() -> UUID? {
        guard dirty, !saving else { return nil }
        let token = UUID()
        state = .pending(token)
        return token
    }

    func isPending(_ token: UUID) -> Bool {
        if case .pending(token) = state { true } else { false }
    }

    mutating func fail(_ token: UUID, message: String) {
        guard isPending(token) else { return }
        state = .failed("笔记保存失败：\(message)")
    }

    mutating func finish(_ token: UUID, created: RecordNote? = nil) -> Bool {
        guard isPending(token) else { return false }
        if let created {
            open(created)
        } else if let previous = selected {
            selected = RecordNote(id: previous.id, review_count: previous.review_count,
                                  platform: note.platform, problem_id: note.problem_id,
                                  problem_title: note.problem_title, status: previous.status,
                                  key_point: note.key_point, notes: note.notes, problem_url: note.problem_url,
                                  next_review_at: previous.next_review_at, difficulty: note.difficulty,
                                  tags: note.tags, is_due: previous.is_due)
            baseline = note
        } else {
            fail(token, message: "未收到新增记录，请刷新后核对。")
            return false
        }
        state = .saved
        return true
    }
}
