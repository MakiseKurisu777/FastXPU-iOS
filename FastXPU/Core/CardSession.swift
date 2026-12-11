import Foundation
import Security

struct CardSession: Codable {
    let accessToken: String
    let expiresAt: Date?

    var reusable: Bool {
        !accessToken.isEmpty && (expiresAt?.timeIntervalSinceNow ?? 0) > 20
    }
}

enum CardSessionStore {
    private static let service = "local.fastxpu.ios.campus-card"

    static func load(account: String) -> CardSession? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        guard let data = result as? Data,
              let session = try? JSONDecoder().decode(CardSession.self, from: data),
              session.reusable else {
            remove(account: account)
            return nil
        }
        return session
    }

    static func save(_ session: CardSession, account: String) {
        guard session.reusable, let data = try? JSONEncoder().encode(session) else {
            remove(account: account)
            return
        }
        let query = item(account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let entry = query.merging(attributes) { _, updated in updated }
            SecItemAdd(entry as CFDictionary, nil)
        }
    }

    static func remove(account: String) {
        SecItemDelete(item(account) as CFDictionary)
    }

    private static func item(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
