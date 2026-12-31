import Foundation
import Testing
@testable import PerchCore

@Test func shellReportsMissingToolsAndFailures() async throws {
    await #expect(throws: ShellError.self) { try await Shell.run("no-such-tool", []) }
    await #expect(throws: ShellError.self) { try await Shell.run("ls", ["/no/such/path"]) }
    #expect(try await Shell.run("ls", ["/usr/bin/true"]) == "/usr/bin/true\n")
}

@Test func shellReadsLargeOutputOnBothPipes() async throws {
    let r = try await Shell.output("sh", ["-c", "head -c 300000 /dev/zero | tr '\\0' e >&2; head -c 300000 /dev/zero | tr '\\0' o; exit 3"])
    #expect(r.out.count == 300_000 && r.err.count == 300_000 && r.status == 3)
}

@Test func shellTimeoutEndsStubbornTools() async {
    let start = Date.now
    do { _ = try await Shell.run("sh", ["-c", "trap '' TERM; while :; do sleep 0.2; done"], timeout: 0.5); Issue.record("expected a timeout") }
    catch { #expect((error as? ShellError)?.timedOut == true) }
    #expect(Date.now.timeIntervalSince(start) < 5)
}

@Test func shellDoesNotWaitForBackgroundChildren() async throws {
    let start = Date.now
    #expect(try await Shell.run("sh", ["-c", "sleep 8 & echo hi"]) == "hi\n")
    #expect(Date.now.timeIntervalSince(start) < 5)
}

@Test func shellRunsManyToolsAtOnce() async throws {
    try await withThrowingTaskGroup(of: String.self) { g in
        for i in 0..<80 { g.addTask { try await Shell.run("sh", ["-c", "sleep 0.3; echo \(i)"], timeout: 15) } }
        var seen = Set<String>()
        for try await line in g { seen.insert(line) }
        #expect(seen.count == 80)
    }
}
