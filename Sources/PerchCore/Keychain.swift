import Foundation
import Security

/// Keeps one secret per service in the login keychain.
public struct Keychain {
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

    public func write(_ secret: String) throws {
        delete()
        let status = SecItemAdd(item.merging([kSecValueData: Data(secret.utf8)]) { a, _ in a } as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw ShellError("Could not save the key: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")")
        }
    }

    public func delete() { SecItemDelete(item as CFDictionary) }
}
