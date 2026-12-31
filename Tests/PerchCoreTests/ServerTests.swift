import Foundation
import Testing
@testable import PerchCore

@Test func listenersMergePortsAndIgnoreDuplicates() {
    let text = "p10\ncnode\nf9\nn*:3000\nf10\nn[::1]:3000\nf11\nn127.0.0.1:9229\np11\ncpostgres\nf3\nn127.0.0.1:5432\n"
    #expect(Servers.parseListeners(text) == [
        Listener(pid: 10, command: "node", ports: [3000, 9229]), Listener(pid: 11, command: "postgres", ports: [5432]),
    ])
    #expect(Servers.parseListeners("").isEmpty)
}

@Test func onlyProjectProcessesCount() {
    func dev(_ c: String, _ cwd: String?) -> Bool { Servers.isDevServer(command: c, cwd: cwd, home: "/Users/a") }
    #expect(dev("node", "/Users/a/code/web"))
    #expect(dev("Python", "/Users/a/code/api"))
    #expect(dev("python3.12", "/Users/a/code/api"))
    #expect(dev("postgres", "/opt/homebrew/var"))
    #expect(!dev("node", "/Users/a/Library/App"))
    #expect(!dev("node", "/Users/a/.vscode/ext"))
    #expect(!dev("node", "/Users/ab/code"))
    #expect(!dev("node", nil))
    #expect(!dev("goland", "/Users/a/code"))
    #expect(!dev("claude", "/Users/a/code"))
    #expect(!dev("ControlCenter", "/"))
}

@Test func containersReadHostPortsAndCrashes() {
    let text = """
    {"ID":"a1","Names":"pg","Ports":"0.0.0.0:5433->5432/tcp, [::]:5433->5432/tcp","State":"running"}
    {"ID":"b2","Names":"setup","Ports":"","State":"restarting"}
    {"ID":"c3","Names":"inner","Ports":"27017/tcp","State":"running"}
    """
    let c = Servers.parseContainers(text)
    #expect(c.map(\.ports) == [[5433], [], []])
    #expect(c.map(\.crashing) == [false, true, false])
}

@Test func savedServersMatchByPort() {
    let web = SavedServer(name: "Web", folder: "/x", command: "pnpm dev", port: 3000)
    let api = SavedServer(name: "API", folder: "/y", command: "pnpm dev", port: 4000)
    let run = [Server(id: "pid-1", name: "x", ports: [3000], kind: .process(pid: 1)), Server(id: "pid-2", name: "z", ports: [9], kind: .process(pid: 2))]
    let all = Servers.merge(running: run, saved: [web, api])
    #expect(all.map(\.name) == ["Web", "API", "z"])
    #expect(all.map(\.isOn) == [true, false, true])
}

@Test func namesKeepRepoInMonorepo() {
    #expect(Servers.name(folder: "/Users/a/studio/apps/web") == "studio web")
    #expect(Servers.name(folder: "/Users/a/studio") == "studio")
}

@Test func guessesCommandFromLockfileAbove() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let web = root.appending(path: "apps/web")
    try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data().write(to: root.appending(path: "pnpm-lock.yaml"))
    try Data(#"{"scripts":{"dev":"next dev"}}"#.utf8).write(to: web.appending(path: "package.json"))
    #expect(Servers.guessCommand(folder: web.path) == "pnpm run dev")
    #expect(Servers.guessCommand(folder: root.path) == "")
}
