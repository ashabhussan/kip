import Foundation
import Testing
@testable import Kip
@testable import KipCore

/// Answers Plane requests, and can hold one back to imitate a slow network.
private actor FakePlane {
    var state = "todo", held: [CheckedContinuation<Void, Never>] = [], holdNext = false, waiting = false

    func hold() { holdNext = true }
    func release() { held.forEach { $0.resume() }; held = [] }

    func answer(_ r: URLRequest) async -> (Data, Int) {
        let path = r.url!.path
        if path.contains("users/me") { return (Data(#"{"id":"me"}"#.utf8), 200) }
        if path.contains("/states") { return (Data(#"{"data":[],"next":null}"#.utf8), 200) }
        if r.httpMethod == "PATCH" { state = "doing"; return (Data(#"{"id":"t"}"#.utf8), 200) }
        let text = #"{"data":[{"id":"t","identifier":"A-1","name":"T","priority":"none","target_date":null,"project_id":"p","state":{"id":"\#(state)","name":"\#(state)","group":"started"}}],"next":null}"#
        if holdNext { holdNext = false; waiting = true; await withCheckedContinuation { held.append($0) } }
        return (Data(text.utf8), 200)
    }
}

@MainActor private struct Kit {
    /// A full path keeps the settings file out of ~/Library/Preferences, where macOS would write it again after the test.
    let folder = FileManager.default.temporaryDirectory.appending(path: "kip-test-\(UUID().uuidString)")
    let name: String, defaults: UserDefaults, keychain: Keychain
    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        name = folder.appending(path: "settings").path
        defaults = UserDefaults(suiteName: name)!
        keychain = Keychain(service: "local.kip.test.\(UUID().uuidString)")
    }
    func store(live: Bool = true, polls: Bool = false) -> Store { Store(live: live, polls: polls, defaults: defaults, keychain: keychain) }
    func cleanUp() {
        defaults.removePersistentDomain(forName: name)
        try? keychain.delete()
        try? FileManager.default.removeItem(at: folder)
    }
}

private func pr(_ sha: String, _ reason: PullRequest.Reason = .reviewRequested) -> PullRequest {
    PullRequest(id: "p", number: 1, title: "T", repo: "r", author: "a", url: URL(string: "https://github.com")!, headSHA: sha, checks: .passed, reason: reason)
}

@MainActor @Test func demoNeverTouchesRealSettings() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    try kit.keychain.write("real")
    kit.defaults.set("acme", forKey: "planeWorkspace")
    kit.defaults.set(Data("servers".utf8), forKey: "savedServers")
    let demo = kit.store(live: false)
    await demo.disconnectPlane()
    demo.save(SavedServer(name: "x", folder: "/x", command: "x", port: 1))
    demo.ignore("a", title: "a")
    await #expect(throws: (any Error).self) { try await demo.connect(Plane(workspace: "x", key: "x"), key: "x") }
    #expect(kit.keychain.read() == "real")
    #expect(kit.defaults.string(forKey: "planeWorkspace") == "acme")
    #expect(kit.defaults.data(forKey: "savedServers") == Data("servers".utf8))
    #expect(kit.defaults.data(forKey: "ignored") == nil)
}

@MainActor @Test func aSlowOldAnswerDoesNotUndoAMove() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let fake = FakePlane(), store = kit.store()
    store.plane = Plane(workspace: "acme", key: "k") { await fake.answer($0) }
    await store.refreshTickets()
    #expect(store.tickets.map(\.state.name) == ["todo"])

    let ticket = try #require(store.tickets.first)
    await fake.hold()
    let slow = Task { await store.refreshTickets() }
    while await !fake.waiting { try await Task.sleep(for: .milliseconds(5)) }
    await store.move(ticket, to: TicketState(id: "doing", name: "doing", group: "started"))
    await fake.release()
    await slow.value
    #expect(store.tickets.map(\.state.name) == ["doing"])
}

@MainActor @Test func cancellingConnectSavesNothing() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let fake = FakePlane(), store = kit.store()
    await fake.hold()
    let connecting = Task { try await store.connect(Plane(workspace: "acme", key: "k") { await fake.answer($0) }, key: "k") }
    while await !fake.waiting { try await Task.sleep(for: .milliseconds(5)) }
    connecting.cancel()
    await fake.release()
    await #expect(throws: CancellationError.self) { try await connecting.value }
    #expect(store.plane == nil && kit.keychain.read() == nil)
}

@MainActor @Test func aMissingKeyIsExplained() async {
    let kit = Kit(); defer { kit.cleanUp() }
    kit.defaults.set("acme", forKey: "planeWorkspace")
    let store = kit.store()
    await store.loadPlane()
    #expect(store.planeKey == .unreadable)
}

@MainActor @Test func approvedPullRequestsStayGoneUntilNewCommits() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var head = "one"
    store.fetchPRs = { GitHub.Found(prs: [pr(head)]) }  // GitHub still lists it, as its search can lag.
    store.sendApproval = { _ in }
    await store.refreshPRs()
    await store.approve(try #require(store.prs.first))
    #expect(store.prs.isEmpty)
    head = "two"
    await store.refreshPRs()
    #expect(store.prs.count == 1)
}

@MainActor @Test func stoppingOnlyTouchesTheGivenServers() async {
    let demo = Store.sample()
    let web = demo.servers[0]
    await demo.stop([web])
    #expect(demo.message == "Web app stopped" && demo.busy.isEmpty)
}

private func command(_ line: String) throws -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", line]
    try p.run()
    return p
}

@MainActor private func add(_ s: SavedServer, to store: Store) async {
    store.save(s)
    await store.refreshServers()
}

@MainActor @Test func aContainerStartedByMakeIsRecognised() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var boxes: [Server] = []
    store.findProcesses = { _ in [] }
    store.findContainers = { boxes }
    store.startChecks = (3, .milliseconds(5))
    store.launch = { _ in
        boxes = [Server(id: "docker-1", name: "shop-db", ports: [5433], kind: .container(id: "1"))]
        return try command("true")
    }
    await add(SavedServer(name: "DB", folder: "/h/shop", command: "make db", port: 5433), to: store)
    await store.toggle(try #require(store.servers.first))
    #expect(store.servers.map(\.name) == ["DB"] && store.servers[0].isOn)
    #expect(store.message == "DB is running")
    #expect(kit.store().saved.first?.container == "shop-db")
}

@MainActor @Test func aSlowServerIsNotStartedTwice() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var runs: [Process] = [], up: [Server] = []
    defer { runs.forEach { $0.terminate() } }
    store.findProcesses = { _ in up }
    store.findContainers = { [] }
    store.startChecks = (2, .milliseconds(5))
    store.launch = { _ in runs.append(try command("exec sleep 30")); return runs.last! }
    await add(SavedServer(name: "Web", folder: "/h/web", command: "x", port: 3000), to: store)
    await store.toggle(try #require(store.servers.first))
    await store.toggle(try #require(store.servers.first))
    #expect(runs.count == 1)
    #expect(store.message?.contains("still starting") == true)

    // Once it was up and then stopped, it can be started again even if its launcher lingers.
    up = [Server(id: "pid-1", name: "web", ports: [3000], kind: .process(pid: 1))]
    await store.refreshServers()
    up = []
    await store.refreshServers()
    await store.toggle(try #require(store.servers.first))
    #expect(runs.count == 2)
}

@MainActor @Test func aSecondRequestForAnApprovedCommitShows() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var listed = [pr("one")], time = Date.now
    store.now = { time }
    store.fetchPRs = { GitHub.Found(prs: listed) }
    store.sendApproval = { _ in }
    await store.refreshPRs()
    await store.approve(try #require(store.prs.first))
    #expect(store.prs.isEmpty)
    listed = []
    await store.refreshPRs()
    listed = [pr("one")]
    await store.refreshPRs()
    #expect(store.prs.count == 1)

    // Asked again before Kip looked: it comes back after ten minutes.
    await store.approve(try #require(store.prs.first))
    #expect(store.prs.isEmpty)
    time += 601
    await store.refreshPRs()
    #expect(store.prs.count == 1)
}

@MainActor @Test func aDraftComingBackWithNewCommitsWarns() async {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var listed = [pr("one")], time = Date.now
    store.now = { time }
    store.openURL = { _, _ in nil }
    store.fetchPRs = { GitHub.Found(prs: listed) }
    await store.refreshPRs()
    store.openPR(pr("one"))
    listed = []
    await store.refreshPRs()
    #expect(store.changedSinceOpened(pr("two")) && !store.changedSinceOpened(pr("one")))
    #expect(kit.store().changedSinceOpened(pr("two")))  // Also after a restart.
    time += 31 * 86_400
    await store.refreshPRs()
    #expect(!store.changedSinceOpened(pr("two")))
}

@MainActor @Test func yourOwnPushIsNotAWarning() {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    store.openURL = { _, _ in nil }
    store.openPR(pr("one", .checksFailed))
    #expect(!store.changedSinceOpened(pr("two", .readyToMerge)))
    #expect(store.changedSinceOpened(pr("two")))
}

/// Holds a keychain write back, as a macOS password prompt does.
private final class Prompt: @unchecked Sendable {
    private let answer = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var used = false, shown = false
    var isShown: Bool { lock.withLock { shown } }
    func write(_ k: Keychain, _ s: String) throws {
        let first = lock.withLock { defer { used = true; shown = true }; return !used }
        if first { _ = answer.wait(timeout: .now() + 10) }
        try k.write(s)
    }
    func allow() { answer.signal() }
}

@MainActor @Test(arguments: [true, false]) func changingYourMindDuringThePromptWins(disconnect: Bool) async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let fake = FakePlane(), store = kit.store(), prompt = Prompt()
    try await store.connect(Plane(workspace: "acme", key: "old") { await fake.answer($0) }, key: "old")
    store.writeKey = { try prompt.write($0, $1) }
    let connecting = Task { try await store.connect(Plane(workspace: "new", key: "new") { await fake.answer($0) }, key: "new") }
    while !prompt.isShown { try await Task.sleep(for: .milliseconds(5)) }
    if disconnect {
        let off = Task { await store.disconnectPlane() }
        while store.plane != nil { try await Task.sleep(for: .milliseconds(5)) }
        prompt.allow()
        await off.value
    } else {
        connecting.cancel()
        prompt.allow()
    }
    await #expect(throws: CancellationError.self) { try await connecting.value }
    #expect(store.plane?.workspace == (disconnect ? nil : "acme"))
    #expect(kit.keychain.read() == (disconnect ? nil : "old"))
    #expect(kit.defaults.string(forKey: "planeWorkspace") == (disconnect ? nil : "acme"))
}

@MainActor @Test func settingsAndKeyMoveFromPerchOnce() async throws {
    let old = Kit(), kit = Kit()
    defer { old.cleanUp(); kit.cleanUp() }
    old.defaults.set("acme", forKey: "planeWorkspace")
    old.store().ignore("pr:1", title: "One")
    try old.keychain.write("secret")
    func open() -> Store {
        Store(polls: false, defaults: kit.defaults, keychain: kit.keychain, older: .init(domain: old.name, keychain: old.keychain))
    }
    let store = open()
    #expect(store.ignored.contains("pr:1"))
    await store.loadPlane()
    #expect(store.plane?.workspace == "acme")
    #expect(kit.keychain.read() == "secret" && old.keychain.read() == nil)

    // Disconnecting sticks: the old settings are not copied again.
    await store.disconnectPlane()
    #expect(open().plane == nil && kit.defaults.string(forKey: "planeWorkspace") == nil)
}

@MainActor @Test func aRefusedKeyIsNotReplacedByTheOlderOne() async throws {
    let old = Kit(), kit = Kit()
    defer { old.cleanUp(); kit.cleanUp() }
    try old.keychain.write("old")
    try kit.keychain.write("new")
    kit.defaults.set("acme", forKey: "planeWorkspace")
    let store = Store(polls: false, defaults: kit.defaults, keychain: kit.keychain, older: .init(domain: old.name, keychain: old.keychain))
    let mine = kit.keychain.service
    store.readKey = { if $0.service == mine { throw ShellError("refused") }; return try $0.find() }
    await store.loadPlane()
    #expect(store.planeKey == .unreadable && store.plane == nil)
    #expect(kit.keychain.read() == "new")
}

@MainActor @Test(arguments: [true, false]) func noOlderKeyIsLeftBehind(connect: Bool) async throws {
    let old = Kit(), kit = Kit()
    defer { old.cleanUp(); kit.cleanUp() }
    try old.keychain.write("old")
    let fake = FakePlane()
    let store = Store(polls: false, defaults: kit.defaults, keychain: kit.keychain, older: .init(domain: old.name, keychain: old.keychain))
    if connect { try await store.connect(Plane(workspace: "acme", key: "new") { await fake.answer($0) }, key: "new") } else { await store.disconnectPlane() }
    #expect(old.keychain.read() == nil)
    #expect(kit.keychain.read() == (connect ? "new" : nil))
}

@MainActor @Test func openingAgainSoonDoesNotCheckAgain() async {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var time = Date.now, asked = 0, works = true
    store.now = { time }
    store.fetchPRs = { asked += 1; if !works { throw ShellError("offline") }; return GitHub.Found(prs: [pr("one")]) }
    await store.checkIfOld()
    time += 10
    await store.checkIfOld()
    #expect(asked == 1)
    time += 60
    works = false
    await store.checkIfOld()
    time += 10
    await store.checkIfOld()  // A failed check counts too.
    #expect(asked == 2 && store.prError != nil && store.prs.count == 1)
}

@MainActor @Test func syncAlwaysChecksButOnlyOnceAtATime() async {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var asked = 0
    store.findProcesses = { _ in [] }
    store.findContainers = { [] }
    store.fetchPRs = { asked += 1; try await Task.sleep(for: .milliseconds(50)); return GitHub.Found(prs: []) }
    await store.checkIfOld()
    #expect(asked == 1)
    let first = Task { await store.sync() }, second = Task { await store.sync() }
    await first.value
    await second.value
    #expect(asked == 2 && !store.syncing && store.updated != nil && store.loadedServers)
}

@MainActor @Test func withoutTheNumberNothingRunsInTheBackground() {
    let kit = Kit(); defer { kit.cleanUp() }
    kit.defaults.set(false, forKey: "showsNumber")  // Set first, so this test never asks the real GitHub.
    let store = kit.store(polls: true)
    #expect(!store.showsNumber && store.timer == nil)
    store.setMinutes(30)
    #expect(store.timer == nil && kit.store().minutes == 30)

    kit.defaults.set(0, forKey: "minutes")
    #expect(kit.store().minutes == 3)  // Never a time that is not in the menu.
}

@MainActor @Test func theNumberSwitchStartsAndStopsTheTimer() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    kit.defaults.set(false, forKey: "showsNumber")
    let store = kit.store(polls: true)
    var asked = 0
    store.fetchPRs = { asked += 1; return GitHub.Found(prs: []) }
    store.setShowsNumber(true)
    let timer = try #require(store.timer)
    while asked == 0 { try await Task.sleep(for: .milliseconds(5)) }
    store.setMinutes(60)
    #expect(timer.isCancelled && store.timer != nil)
    store.setShowsNumber(false)
    #expect(store.timer == nil && !kit.store().showsNumber)
}

@MainActor @Test func movingTheClockBackDoesNotStopChecks() async {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var time = Date.now, asked = 0
    store.now = { time }
    store.fetchPRs = { asked += 1; return GitHub.Found(prs: []) }
    await store.checkIfOld()
    time -= 3600
    await store.refreshPRs()
    #expect(asked == 2)
    time -= 3600
    await store.checkIfOld()
    #expect(asked == 3)
}

@MainActor @Test func anOpenPanelKeepsChecking() async throws {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var time = Date.now, asked = 0
    store.now = { time }
    store.tick = .milliseconds(5)
    store.findProcesses = { _ in [] }
    store.findContainers = { [] }
    store.fetchPRs = { asked += 1; return GitHub.Found(prs: []) }
    let panel = Task { await store.watch() }
    defer { panel.cancel() }
    func wait(for count: Int) async throws {
        for _ in 0..<400 where asked < count { try await Task.sleep(for: .milliseconds(5)) }
    }
    try await wait(for: 1)
    time += 100
    try await Task.sleep(for: .milliseconds(100))
    #expect(asked == 1)
    time += 100
    try await wait(for: 2)
    try await Task.sleep(for: .milliseconds(100))
    #expect(asked == 2)
}

@MainActor @Test func aFailedCheckIsTriedAgainSoon() async {
    let kit = Kit(); defer { kit.cleanUp() }
    let store = kit.store()
    var works = false
    store.fetchPRs = { if !works { throw ShellError("offline") }; return GitHub.Found(prs: []) }
    store.setMinutes(60)
    await store.refreshPRs()
    #expect(store.nextCheck == .seconds(60))
    works = true
    await store.refreshPRs()
    #expect(store.nextCheck == .seconds(3600))
}
