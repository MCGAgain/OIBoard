import Foundation
import Security
import CryptoKit

enum Vault {
    static func passwordAccount(_ server: String, _ username: String) -> String {
        let scope = String(server.utf8.count) + ":" + server + username
        return SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func passwordKey(_ server: String, _ username: String) -> [String: Any] {
        key(passwordAccount(server, username), service: "com.oiboard.mac.password")
    }

    static func password(for server: String, username: String) throws -> String? {
        try read(passwordKey(server, username))
    }

    private static func usernameKey(_ server: String) -> [String: Any] {
        key(passwordAccount(server, ""), service: "com.oiboard.mac.username")
    }

    static func rememberedUsername(for server: String) throws -> String? {
        try read(usernameKey(server))
    }

    static func remember(_ password: String, for server: String, username: String) throws {
        try save(password, to: passwordKey(server, username))
        try save(username, to: usernameKey(server))
    }

    static func forget(_ server: String, username: String) throws {
        try delete(passwordKey(server, username))
        if try rememberedUsername(for: server)?.utf8.elementsEqual(username.utf8) == true {
            try delete(usernameKey(server))
        }
    }

    private static func delete(_ item: [String: Any]) throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ServiceError.message("无法删除已存密码，请检查钥匙串授权。")
        }
    }

    private static func key(_ server: String, service: String = "com.oiboard.mac.session") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: server]
    }

    static func token(for server: String) -> String? {
        try? read(key(server))
    }

    @concurrent static func asyncToken(for server: String) async -> String? {
        token(for: server)
    }

    private static func read(_ key: [String: Any]) throws -> String? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else {
            throw ServiceError.message("无法读取钥匙串，请检查系统授权。")
        }
        return String(data: bytes, encoding: .utf8)
    }

    static func store(_ token: String, for server: String) throws {
        try save(token, to: key(server))
    }

    private static func save(_ value: String, to query: [String: Any]) throws {
        let values = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(values) { _, rhs in rhs }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ServiceError.message("无法写入钥匙串，请检查系统授权。") }
    }

    static func remove(_ server: String) {
        SecItemDelete(key(server) as CFDictionary)
    }
}
