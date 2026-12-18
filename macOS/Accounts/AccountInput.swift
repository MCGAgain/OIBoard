import Foundation

struct AccountInput: Encodable, Sendable {
    let platform: String?
    let handle: String
    let alias: String
    let is_primary: Bool?

    static func cleaned(_ value: String) -> String? {
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    // Omit unchanged primary status and any platform credentials on edits.
    init?(platform: String?, handle: String, alias: String, is_primary: Bool?) {
        guard let handle = Self.cleaned(handle) else { return nil }
        self.platform = platform
        self.handle = handle
        self.alias = Self.cleaned(alias) ?? ""
        self.is_primary = is_primary
    }
}
