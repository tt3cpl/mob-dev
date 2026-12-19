import Foundation
import Security

struct SecureSessionStore {
    private let service = "ru.tt3cpl.lab3chat.session"

    func read() -> Session? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    func save(_ session: Session) throws {
        let data = try JSONEncoder().encode(session)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ChatError.server }
        } else if status != errSecSuccess { throw ChatError.server }
    }

    func clear() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service] as CFDictionary)
    }
}

struct LocalStore {
    private let defaults = UserDefaults.standard
    private func key(_ user: String) -> String {
        "chat.local." + Data(user.utf8).base64EncodedString()
    }

    struct Contents: Codable {
        var drafts: [String: String] = [:]
        var outgoing: [Outgoing] = []
    }

    func read(_ user: String) -> Contents {
        guard let data = defaults.data(forKey: key(user)),
              var contents = try? JSONDecoder().decode(Contents.self, from: data) else { return Contents() }
        for index in contents.outgoing.indices where contents.outgoing[index].status == .sending {
            contents.outgoing[index].status = .uncertain
        }
        return contents
    }

    func save(_ contents: Contents, user: String) {
        if let data = try? JSONEncoder().encode(contents) { defaults.set(data, forKey: key(user)) }
    }

    func clear(_ user: String) { defaults.removeObject(forKey: key(user)) }
}
