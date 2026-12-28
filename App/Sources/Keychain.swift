import Foundation
import Security

/// The appdb login. Kept on this iPhone only: not synced to iCloud, not restored to another device.
enum Keychain {
    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "AppShelf", kSecAttrAccount as String: "login"]

    static func read() -> String? {
        var q = item
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func write(_ login: String?) {
        SecItemDelete(item as CFDictionary)
        guard let login else { return }
        var q = item
        q[kSecValueData as String] = Data(login.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
