import Foundation
import Security

/// The person's Metron API token, kept in the Keychain so that backups never contain it.
enum MetronToken {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "Tracker.metron"
    ]

    static func load() -> String? {
        var item: CFTypeRef?
        let search = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        remove()
        let item = query.merging([
            kSecValueData: Data(token.utf8),
            // chapters can be marked as read while the device is locked
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }
}
