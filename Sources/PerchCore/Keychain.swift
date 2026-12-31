import Foundation
import Security

/// Keeps one secret per service in the login keychain.
public struct Keychain: Sendable {
    let service: String
    public init(service: String) { self.service = service }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
    }

    public func read() -> String? {
        var out: CFTypeRef?
        let ask = item.merging([kSecReturnData: true]) { a, _ in a }
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Updates in place, so a failure never loses the secret already saved.
    public func write(_ secret: String) throws {
        let data = [kSecValueData: Data(secret.utf8)] as [CFString: Any]
        var status = SecItemUpdate(item as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(data) { a, _ in a } as CFDictionary, nil) }
        try check(status, "Could not save the key")
    }

    /// Throws when the secret may still be there.
    public func delete() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status, "Could not remove the key") }
    }

    private func check(_ status: OSStatus, _ problem: String) throws {
        guard status == errSecSuccess else {
            throw ShellError("\(problem): \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")")
        }
    }
}
