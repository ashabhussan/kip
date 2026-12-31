import Foundation
import Testing
@testable import KipCore

@Test func keychainKeepsReplacesAndDeletes() throws {
    let k = Keychain(service: "local.kip.test.\(UUID().uuidString)")
    defer { try? k.delete() }
    #expect(k.read() == nil)
    try k.write("one")
    try k.write("two")
    #expect(k.read() == "two")
    try k.delete()
    try k.delete()  // Already gone is fine.
    #expect(k.read() == nil)
}
