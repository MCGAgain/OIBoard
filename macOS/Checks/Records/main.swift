import Foundation

let query = RecordQuery(platform: "cf", date: "2026-12-18", page: 3).parameters
precondition(query["offset"] == "100" && query["limit"] == "50" && query["paged"] == "1")
precondition(query["start_date"] == "2026-12-18" && query["end_date"] == query["start_date"])
var note = RecordDraft(platform: "cf", problem_id: "1A", problem_title: "剧院广场")
note.notes = "思路\n```cpp\nint main() {}\n```"
let data = try JSONEncoder().encode(note)
let restored = try JSONDecoder().decode(RecordDraft.self, from: data)
precondition(restored == note)
precondition(RecordBlock.parse(restored.notes) == [.text("思路"), .code("cpp", "int main() {}")])
precondition(RecordBlock.parse("~~~py\n  x = 1") == [.code("py", "  x = 1")])
print("Records OK")
