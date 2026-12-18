import Foundation

@main enum AccountChecks {
    static func main() throws {
        precondition(AccountInput.cleaned("  \t\n　") == nil)
        precondition(AccountInput.cleaned("  小 王  ") == "小 王")
        let edit = AccountInput(platform: nil, handle: "  abc ", alias: "  ", is_primary: nil)
        let data = try JSONEncoder().encode(edit)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: String]
        precondition(json == ["handle": "abc", "alias": ""])
        print("Account checks passed")
    }
}
