import Foundation

@main struct MistakeEditorCheck {
    static func main() {
        let original = RecordNote(id: 7, review_count: 3, platform: "luogu", problem_id: "P1",
                                  problem_title: "Example", status: "mastered", key_point: nil,
                                  notes: "original", problem_url: nil, next_review_at: nil,
                                  difficulty: nil, tags: nil, is_due: false)
        var editor = MistakeEditor()
        editor.open(original)
        var changed = original.draft
        changed.notes = "unsaved"
        editor.edit(changed)
        let failed = editor.beginSave()!
        editor.leavePage()
        precondition(editor.saving && editor.note == changed)
        precondition(editor.beginSave() == nil)
        editor.fail(failed, message: "offline")
        editor.leavePage()
        precondition(editor.saveError?.contains("offline") == true && !editor.saving)
        precondition(editor.dirty && editor.note == changed && editor.selected?.review_count == 3)
        editor.edit(original.draft)
        precondition(!editor.dirty && editor.saveError == nil && !editor.saved)

        editor.edit(changed)
        let expired = editor.beginSave()!
        editor.resetSession()
        precondition(editor.dirty && !editor.saving && editor.selected?.mastered == true)
        let retry = editor.beginSave()!
        precondition(!editor.finish(expired))
        editor.fail(expired, message: "expired")
        precondition(editor.saving && editor.saveError == nil && editor.dirty)
        precondition(editor.finish(retry))
        precondition(editor.saved && !editor.dirty && editor.selected?.notes == "unsaved")
        precondition(editor.selected?.review_count == 3 && editor.selected?.mastered == true)
        editor.resetSession()
        precondition(!editor.editing && editor.selected == nil && !editor.saved)

        let seed = RecordDraft(problem_id: "P1", problem_title: "Example")
        editor.open(nil, draft: seed)
        let first = editor.beginSave()!
        editor.open(nil, draft: seed)
        precondition(!editor.finish(first, created: original))
        precondition(editor.dirty && !editor.saved && editor.note == seed)
        let create = editor.beginSave()!
        precondition(editor.finish(create, created: original))
        precondition(editor.note.id == 7 && !editor.dirty && editor.saved)
        editor.edit(changed)
        let pending = editor.beginSave()!
        changed.notes = "newer"
        editor.edit(changed)
        precondition(!editor.finish(pending) && editor.note.notes == "newer" && !editor.saved)
        editor.open(editor.selected)
        precondition(!editor.dirty && !editor.saved && editor.note.notes == "original")
        editor.leavePage()
        precondition(!editor.editing && editor.selected == nil)
        print("Mistake editor checks passed")
    }
}
