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
    {"ID":"d4","Names":"minio","Ports":"0.0.0.0:9000-9001->9000-9001/tcp","State":"running","Labels":"a=b,com.docker.compose.project.working_dir=/h/shop,c=d"}
    {"ID":"c3","Names":"inner","Ports":"27017/tcp","State":"running"}
    """
    let c = Servers.parseContainers(text)
    #expect(c.map(\.ports) == [[5433], [], [9000, 9001], []])
    #expect(c.map(\.crashing) == [false, true, false, false])
    #expect(c[2].workingFolder == "/h/shop")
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

private func running(_ pid: Int32, _ name: String, _ port: Int, in folder: String?, recognized: Bool = true) -> Server {
    Server(id: "pid-\(pid)", name: name, ports: [port], kind: .process(pid: pid), workingFolder: folder, recognized: recognized)
}

@Test func aSharedPortNeedsTheRightFolder() {
    let a = SavedServer(name: "A", folder: "/h/a", command: "x", port: 3000), b = SavedServer(name: "B", folder: "/h/b", command: "x", port: 3000)
    let all = Servers.merge(running: [running(1, "b", 3000, in: "/h/b/apps/web")], saved: [a, b])
    #expect(all.map(\.name) == ["A", "B"])
    #expect(all.map(\.kind) == [.stopped, .process(pid: 1)])
    #expect(all[0].blockedBy == "b")
}

@Test func anotherProjectKeepsItsOwnRow() {
    let web = SavedServer(name: "Web", folder: "/h/web", command: "pnpm dev", port: 3000)
    let box = Server(id: "docker-1", name: "client-db", ports: [3000], kind: .container(id: "1"))
    #expect(Servers.merge(running: [box], saved: [web]).map(\.name) == ["Web", "client-db"])
    #expect(Servers.merge(running: [running(1, "web-old", 3000, in: "/h/web-old")], saved: [web]).map(\.isOn) == [false, true])
    // An unknown program is named as the reason, but never offered for stopping.
    let system = Servers.merge(running: [running(2, "ControlCenter", 3000, in: "/", recognized: false)], saved: [web])
    #expect(system.count == 1 && system[0].blockedBy == "ControlCenter")
}

@Test func theHomeFolderDoesNotClaimEveryProject() {
    let loose = SavedServer(name: "Loose", folder: "~/", command: "x", port: 3000)
    let home = NSHomeDirectory()
    #expect(Servers.merge(running: [running(1, "web", 3000, in: home + "/web")], saved: [loose])[0].isOn == false)
    #expect(Servers.merge(running: [running(1, "web", 3000, in: home)], saved: [loose])[0].isOn)
}

@Test func composeContainersMatchTheirFolder() {
    let shop = SavedServer(name: "Shop", folder: "/h/shop", command: "make up", port: 9000)
    let box = Server(id: "docker-1", name: "minio", ports: [9000], kind: .container(id: "1"), workingFolder: "/h/shop")
    #expect(Servers.merge(running: [box], saved: [shop]).map(\.kind) == [.container(id: "1")])
}

@Test func workersFoldIntoTheirParent() {
    let info = Servers.parseProcesses("""
      10     1  2048 python uvicorn app --reload
      11    10  4096 python worker
      12    11  4096 python deep worker
      20     1  1024 node other
    """)
    #expect(info[11] == .init(parent: 10, memoryMB: 4, args: "python worker"))
    let all = [10, 11, 12].map { Listener(pid: $0, command: "python", ports: [8000]) } + [Listener(pid: 20, command: "node", ports: [3000])]
    #expect(Servers.withoutWorkers(all, info).map(\.pid) == [10, 20])
    // A child with a port of its own is a separate server.
    let own = [Listener(pid: 10, command: "python", ports: [8000]), Listener(pid: 11, command: "python", ports: [9000])]
    #expect(Servers.withoutWorkers(own, info).count == 2)
}

@Test func onlyRealWatchersAreStoppedWithTheirServer() {
    #expect(Servers.isWatcher("node --watch server.js") && Servers.isWatcher("node /x/bin/nodemon app.js"))
    #expect(!Servers.isWatcher("node /usr/bin/codex") && !Servers.isWatcher("-zsh") && !Servers.isWatcher("node turbo dev"))
}

@Test func aPortForwarderIsNeverTheServer() {
    #expect(["limactl", "ssh", "com.docker.backend", "com.docke", "colima", "OrbStack Helper"].allSatisfy(Servers.isForwarder))
    #expect(!["node", "python3.12", "server", "postgres"].contains(where: Servers.isForwarder))
    let saved = SavedServer(name: "Studio", folder: "/h/studio", command: "docker compose up", port: 5433)
    let lima = Server(id: "pid-9", name: "limactl", ports: [5433], kind: .process(pid: 9), workingFolder: "/h/studio", recognized: false, forwards: true)
    let box = Server(id: "docker-1", name: "studio-db", ports: [5433], kind: .container(id: "1"), workingFolder: "/h/studio")
    #expect(Servers.merge(running: [lima, box], saved: [saved]).map(\.kind) == [.container(id: "1")])
    // Without the container the port is only taken, and there is nothing to stop.
    let alone = Servers.merge(running: [lima], saved: [saved])
    #expect(alone.map(\.kind) == [.stopped] && alone[0].blockedBy == "limactl")
}

@Test func aComposeFileAboveTheFolderFits() {
    let api = SavedServer(name: "API", folder: "/h/repo/apps/api", command: "make up", port: 4000)
    func box(_ folder: String?) -> Server { Server(id: "docker-1", name: "repo-api", ports: [4000], kind: .container(id: "1"), workingFolder: folder) }
    #expect(Servers.fits(box("/h/repo"), api))
    #expect(!Servers.fits(box("/h/other"), api) && !Servers.fits(box("/"), api) && !Servers.fits(box(nil), api))
    var known = api
    known.container = "repo-api"
    #expect(Servers.fits(box(nil), known))
}

@Test func serversSavedByAnOlderPerchStillLoad() throws {
    let old = #"[{"id":"81A0F517-C669-4F9B-91BE-7A0A9001C244","name":"Web","folder":"/x","command":"pnpm dev","port":3000}]"#
    #expect(try JSONDecoder().decode([SavedServer].self, from: Data(old.utf8)).first?.container == nil)
}
