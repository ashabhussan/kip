import Foundation
import Testing
@testable import PerchCore

/// Starts a real server on a spare port, finds it, and stops it through the same code the app uses.
@Test func startsFindsAndStopsARealServer() async throws {
    let folder = FileManager.default.currentDirectoryPath + "/Tests"
    let port = Int.random(in: 42_000...48_000)
    let saved = SavedServer(name: "Live test", folder: folder, command: "exec python3 -m http.server \(port) --bind 127.0.0.1", port: port)
    defer { try? FileManager.default.removeItem(at: Servers.logFile(saved)) }

    func current() async throws -> Server {
        Servers.merge(running: try await Servers.processes(), saved: [saved]).first { $0.saved == saved }!
    }
    func wait(on: Bool) async throws -> Server {
        for _ in 0..<60 {
            let s = try await current()
            if s.isOn == on { return s }
            try await Task.sleep(for: .milliseconds(250))
        }
        return try await current()
    }

    #expect(try await current().isOn == false)
    try Servers.start(saved)
    let running = try await wait(on: true)
    #expect(running.isOn)

    // A stale row, whose port no longer matches the process, must not stop anything.
    try await Servers.stop(Server(id: "stale", name: "stale", ports: [1], kind: running.kind))
    #expect(try await current().isOn)

    try await Servers.stop(running)
    #expect(try await wait(on: false).isOn == false)
}

@Test func startReportsMissingFolder() {
    #expect(throws: ShellError.self) {
        try Servers.start(SavedServer(name: "x", folder: "/no/such/folder", command: "true", port: 1))
    }
}
