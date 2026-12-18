import Foundation

@main struct ScopeChecks {
    static func main() {
        let server = "https://example.test/board"
        let scope = Vault.passwordAccount(server, "alice")
        for other in ["https://other.test/board", server + "/other", "https://example.test:444/board"] {
            precondition(scope != Vault.passwordAccount(other, "alice"))
        }
        precondition(scope != Vault.passwordAccount(server, "Alice"))
        precondition(Vault.passwordAccount(server + "/a", "b") != Vault.passwordAccount(server, "a/b"))
        print("Password isolation OK")
    }
}
