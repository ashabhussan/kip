import Foundation
import Testing
@testable import PerchCore

private struct Live {
    let saved: SavedServer
    let folder: URL

    /// Runs outside the home folder on purpose: a saved server must be found wherever it is.
    init(_ script: (Int) -> String) throws {
        folder = URL(fileURLWithPath: "/private/tmp/perch-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let port = Int.random(in: 42_000...48_000)
        saved = SavedServer(name: "Live test", folder: folder.path, command: script(port), port: port)
    }

    func current() async throws -> Server {
        Servers.merge(running: try await Servers.processes(saved: [saved]), saved: [saved]).first { $0.saved == saved }!
    }

    func wait(on: Bool) async throws -> Server {
        for _ in 0..<60 {
            let s = try await current()
            if s.isOn == on { return s }
            try await Task.sleep(for: .milliseconds(250))
        }
        return try await current()
    }

    func cleanUp() async {
        if let s = try? await current(), case .process(let pid) = s.kind { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: Servers.logFile(saved))
    }
}

/// Starts a real server on a spare port, finds it, and stops it through the same code the app uses.
@Test func startsFindsAndStopsARealServer() async throws {
    let live = try Live { "exec python3 -m http.server \($0) --bind 127.0.0.1" }
    #expect(try await live.current().isOn == false)
    try Servers.start(live.saved)
    let running = try await live.wait(on: true)
    #expect(running.isOn && running.webPort == live.saved.port)

    // A stale row, whose port no longer matches the process, must not stop anything.
    try await Servers.stop(Server(id: "stale", name: "stale", ports: [1], kind: running.kind))
    #expect(try await live.current().isOn)

    try await Servers.stop(running)
    #expect(try await live.current().isOn == false)
    await live.cleanUp()
}

@Test func stopSaysWhenAServerRefuses() async throws {
    let live = try Live { "exec python3 -c 'import signal,http.server as h; signal.signal(signal.SIGTERM, signal.SIG_IGN); h.HTTPServer((\"127.0.0.1\",\($0)),h.SimpleHTTPRequestHandler).serve_forever()'" }
    try Servers.start(live.saved)
    let running = try await live.wait(on: true)
    #expect(running.isOn)
    await #expect(throws: ShellError.self) { try await Servers.stop(running, patience: 1) }
    await live.cleanUp()
}

@Test func startReportsMissingFolder() {
    #expect(throws: ShellError.self) {
        try Servers.start(SavedServer(name: "x", folder: "/no/such/folder", command: "true", port: 1))
    }
}
