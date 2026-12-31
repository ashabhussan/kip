import Foundation
import Testing
@testable import PerchCore

@Test func shellReportsMissingToolsAndFailures() async throws {
    await #expect(throws: ShellError.self) { try await Shell.run("no-such-tool", []) }
    await #expect(throws: ShellError.self) { try await Shell.run("ls", ["/no/such/path"]) }
    #expect(try await Shell.run("ls", ["/usr/bin/true"]) == "/usr/bin/true\n")
}
