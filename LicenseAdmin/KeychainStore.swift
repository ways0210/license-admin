import Foundation
import Security

/// 令牌只存在手机钥匙串里，代码和安装包里都不带
enum KeychainStore {
    private static let service = "com.sushenting.licenseadmin"
    /// 管设备名单的 Cloudflare 令牌
    private static let defaultAccount = "cf-api-token"
    /// 卡密页单独用的 Cloudflare 令牌，跟名单那把分开存，互不影响
    static let cardKeyAccount = "cf-api-token-cardkey"

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ value: String) {
        save(value, account: defaultAccount)
    }

    static func save(_ value: String, account: String) {
        let query = baseQuery(account)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> String? {
        load(account: defaultAccount)
    }

    static func load(account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    static func clear() {
        clear(account: defaultAccount)
    }

    static func clear(account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }
}
