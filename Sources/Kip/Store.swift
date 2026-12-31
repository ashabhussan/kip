import AppKit
import KipCore
import ServiceManagement

@MainActor
final class Store: ObservableObject {
    @Published var prs: [PullRequest] = []
    @Published var servers: [Server] = []
    @Published var prError: String?
    @Published var serverError: String?
    @Published private(set) var message: String?
    @Published var tickets: [Ticket] = []
    @Published var ticketError: String?
    @Published var loadedTickets = false
    @Published var states: [String: [TicketState]] = [:]
    @Published var plane: Plane?
    enum KeyState { case idle, waiting, unreadable }
    /// Whether the saved Plane key is still being read, or could not be.
    @Published private(set) var planeKey = KeyState.idle
    @Published var loadedPRs = false
    @Published private(set) var syncing = false
    /// The number in the menu bar is the only reason to check while the panel is closed.
    @Published private(set) var showsNumber = true
    @Published private(set) var minutes = 3
    static let minuteChoices = [1, 3, 5, 15, 30, 60]
    private let polls: Bool
    private(set) var timer: Task<Void, Never>?
    /// When GitHub last answered.
    @Published private(set) var updated: Date?
    @Published var loadedServers = false
    @Published var busy: Set<String> = []
    @Published private(set) var saved: [SavedServer] = []
    @Published private(set) var ignored = IgnoreList()
    @Published private(set) var undoID: String?
    @Published private var linkChoices: [String: LinkChoice] = [:]

    var shownPRs: [PullRequest] { prs.filter { !ignored.contains($0.ignoreID) } }
    var shownTickets: [Ticket] { tickets.filter { !ignored.contains($0.ignoreID) } }
    var shownServers: [Server] { servers.filter { !ignored.contains($0.ignoreID) } }

    /// When Kip last asked, even if there was no answer.
    private var lastPRs = Date.distantPast
    private var prCheck: Task<Void, Never>?
    private var gitHubFailed = false
    /// How often an open panel looks for servers.
    var tick = Duration.seconds(5)
    private let key = "savedServers"
    private let ignoredKey = "ignored"
    private let linksKey = "links"
    private let live: Bool
    private let defaults: UserDefaults
    private let openedKey = "openedCommits"
    /// The commit each pull request had when you last opened it from Kip.
    @Published private var opened: [String: Opened] = [:]
    private struct Opened: Codable { var sha: String, seen: Date }
    /// GitHub's search can lag behind an approval, so hide what was approved for a few minutes.
    private var approved: [String: (sha: String, at: Date)] = [:]
    var now: () -> Date = { .now }
    /// Goes up with every Plane request. An answer to an older one is dropped.
    private var planeTurn = 0
    /// Goes up when you disconnect, so a connection still being saved is dropped.
    private var disconnects = 0
    private var savingKey = false
    private var keychainWork: Task<Void, Never>?
    var readKey: @Sendable (Keychain) throws -> String? = { try $0.find() }
    var writeKey: @Sendable (Keychain, String) throws -> Void = { try $0.write($1) }
    private var statesRead: [String: Date] = [:]
    private var messageTurn = 0
    private var lastContainers: [Server] = []
    /// Commands that have not opened their port yet, by saved server.
    private var starting: [String: Process] = [:]
    var findProcesses: ([SavedServer]) async throws -> [Server] = { try await Servers.processes(saved: $0) }
    var findContainers: () async -> [Server]? = { await Servers.containers() }
    var launch: (SavedServer) throws -> Process = { try Servers.start($0) }
    /// How often, and how many times, to look for the port of a server that was just started.
    var startChecks = (count: 40, pause: Duration.milliseconds(750))
    var openURL: (URL, LinkChoice) -> String? = { Links.open($0, $1) }
    var fetchPRs: () async throws -> GitHub.Found = { try await GitHub.fetch() }
    var sendApproval: (PullRequest) async throws -> Void = { try await GitHub.approve($0) }
    private let workspaceKey = "planeWorkspace"
    private let keychain: Keychain
    private let older: Older?
    /// Where the app kept its settings and Plane key when it was called Perch.
    struct Older { var domain = "local.perch.app", keychain = Keychain(service: "local.perch.plane") }
    private var planeUser: String?
    private var lastTickets = Date.distantPast

    /// `polls` is off in tests, which bring their own settings and keychain item.
    init(live: Bool = true, polls: Bool = true, defaults: UserDefaults = .standard, keychain: Keychain = Keychain(service: "io.github.ashabhussan.kip.plane"), older: Older? = nil) {
        self.live = live
        self.polls = polls
        self.defaults = defaults
        self.keychain = keychain
        self.older = older
        guard live else { return }
        if let older { moveSettings(from: older.domain) }
        if let data = defaults.data(forKey: ignoredKey) {
            ignored = (try? JSONDecoder().decode(IgnoreList.self, from: data)) ?? IgnoreList()
        }
        if let data = defaults.data(forKey: key) {
            saved = (try? JSONDecoder().decode([SavedServer].self, from: data)) ?? []
        }
        if let data = defaults.data(forKey: linksKey) {
            linkChoices = (try? JSONDecoder().decode([String: LinkChoice].self, from: data)) ?? [:]
        }
        if let data = defaults.data(forKey: openedKey) {
            opened = (try? JSONDecoder().decode([String: Opened].self, from: data)) ?? [:]
        }
        showsNumber = defaults.object(forKey: "showsNumber") as? Bool ?? true
        if let saved = defaults.object(forKey: "minutes") as? Int, Self.minuteChoices.contains(saved) { minutes = saved }
        restartTimer()
        guard polls else { return }
        // Separate, because macOS may be waiting for you to answer its keychain question.
        Task { [weak self] in await self?.loadPlane() }
    }

    func setShowsNumber(_ on: Bool) {
        showsNumber = on
        if live { defaults.set(on, forKey: "showsNumber") }
        restartTimer()
    }

    func setMinutes(_ m: Int) {
        minutes = m
        if live { defaults.set(m, forKey: "minutes") }
        restartTimer()
    }

    /// Keeps the number fresh while the panel is closed. Without the number there is nothing to do.
    private func restartTimer() {
        timer?.cancel()
        timer = nil
        guard live, polls, showsNumber else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                // Its own task, so changing the setting does not cut a check short.
                await Task { [weak self] in await self?.checkIfOld() }.value
                guard let wait = self?.nextCheck else { return }
                try? await Task.sleep(for: wait)
            }
        }
    }

    /// Sooner after a failed check, which is likely just after your Mac wakes, before it is online.
    var nextCheck: Duration { .seconds(gitHubFailed ? 60 : minutes * 60) }

    private func moveSettings(from domain: String) {
        guard !defaults.bool(forKey: "movedSettings") else { return }
        defaults.set(true, forKey: "movedSettings")
        let old = defaults.persistentDomain(forName: domain) ?? [:]
        for k in [key, ignoredKey, linksKey, openedKey, workspaceKey] where defaults.object(forKey: k) == nil {
            if let value = old[k] { defaults.set(value, forKey: k) }
        }
    }

    /// Asks GitHub and Plane, unless Kip did so within the last minute, or the time you give.
    func checkIfOld(_ age: TimeInterval = 60) async {
        async let prs: Void = refreshPRs(ifOlderThan: age)
        async let tickets: Void = refreshTickets(ifOlderThan: age)
        _ = await (prs, tickets)
    }

    /// Checks everything now, however recent the last check was.
    func sync() async {
        guard live else { return say("This is the demo, so there is nothing to check") }
        guard !syncing else { return }
        syncing = true
        async let prs: Void = refreshPRs()
        async let tickets: Void = refreshTickets()
        async let servers: Void = refreshServers()
        _ = await (prs, tickets, servers)
        syncing = false
    }

    var updatedText: String {
        guard let updated else { return "Check now" }
        let age = now().timeIntervalSince(updated)
        return "Check now. Updated " + (age < 60 ? "just now" : updated.formatted(.relative(presentation: .numeric, unitsStyle: .wide)))
    }

    /// No age means always check. A time in the future means the Mac's clock was moved back, so it counts as old.
    private func isOld(_ last: Date, _ age: TimeInterval) -> Bool {
        age <= 0 || !(0..<age).contains(now().timeIntervalSince(last))
    }

    /// Runs for as long as the panel is open.
    func watch() async {
        guard live else { return }
        var age: TimeInterval = 60
        while !Task.isCancelled {
            Task { [age] in await checkIfOld(age) }  // Its own task, so closing the panel does not cut it short.
            age = 180  // While the panel stays open, every 3 minutes is enough.
            await refreshServers()
            try? await Task.sleep(for: tick)
        }
    }

    func refreshPRs(ifOlderThan age: TimeInterval = 0) async {
        guard live, isOld(lastPRs, age) else { return }
        if let prCheck { return await prCheck.value }  // Already asking, so wait for that answer.
        let check = Task { await askGitHub() }
        prCheck = check
        await check.value
        prCheck = nil
    }

    private func askGitHub() async {
        lastPRs = now()
        gitHubFailed = true
        do {
            let found = try await fetchPRs()
            gitHubFailed = false
            let asked = Set(found.prs.filter { $0.reason == .reviewRequested }.map(\.id))
            // Once GitHub has caught up, a new request for the same commit is a real one.
            approved = approved.filter { now().timeIntervalSince($0.value.at) < 600 && (found.warning != nil || asked.contains($0.key)) }
            prs = found.prs.filter { approved[$0.id]?.sha != $0.headSHA || $0.reason != .reviewRequested }
            prError = found.warning
            updated = now()
            // A draft leaves the list and can come back with new commits, so forget only after a month away.
            for pr in found.prs { opened[pr.id]?.seen = now() }
            opened = opened.filter { now().timeIntervalSince($0.value.seen) < 30 * 86_400 }
            saveOpened()
        } catch let e as GitHub.SetupNeeded { prError = e.localizedDescription
        } catch { prError = "GitHub did not answer: \(error.localizedDescription)" }
        loadedPRs = true
    }

    /// Reading the keychain can show a macOS prompt, so keep it off the main thread.
    func loadPlane() async {
        guard live, plane == nil, planeKey != .waiting, let workspace = defaults.string(forKey: workspaceKey) else { return }
        planeKey = .waiting
        let turn = planeTurn, older = older?.keychain, read = readKey
        let secret = try? await onKeychain { k -> String? in
            // Only a missing key means it was never moved. A refused one must not be replaced by the older one.
            if let now = try read(k) { return now }
            guard let older, let old = try read(older) else { return nil }
            try k.write(old)
            try? older.delete()
            return old
        }
        guard turn == planeTurn, plane == nil else { return }  // You connected or disconnected meanwhile.
        guard let secret else { planeKey = .unreadable; return }
        planeKey = .idle
        plane = Plane(workspace: workspace, key: secret)
        await refreshTickets()
    }

    /// Checks the key with Plane first, so a wrong one is never saved.
    func connect(_ p: Plane, key: String) async throws {
        guard live else { throw ShellError("This is the demo, so nothing is saved") }
        let turn = disconnects
        func checkWanted() throws { if Task.isCancelled || turn != disconnects { throw CancellationError() } }
        let user = try await p.myID()
        let found = try await p.openTickets(assignee: user)
        try checkWanted()
        guard !savingKey else { throw ShellError("macOS is still asking about the last key. Answer it, then try again.") }
        savingKey = true
        defer { savingKey = false }
        let write = writeKey, secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = try await onKeychain { k in
            let old = k.read()
            try write(k, secret)
            return old
        }
        // macOS may have asked for your password meanwhile, and you may have changed your mind.
        do { try checkWanted() } catch {
            let keep = turn == disconnects ? old : nil
            try await onKeychain { k in if let keep { try write(k, keep) } else { try k.delete() } }
            throw error
        }
        planeTurn += 1
        defaults.set(p.workspace, forKey: workspaceKey)
        plane = p; planeUser = user; tickets = found; ticketError = nil; loadedTickets = true; lastTickets = now()
        planeKey = .idle; states = [:]; statesRead = [:]
        if let older = older?.keychain {
            do { try await onKeychain { _ in try older.delete() } } catch { say(Self.stillThere([older.service])) }
        }
        await loadStates()
    }

    private static func stillThere(_ names: [String]) -> String {
        "A Plane key is still in your keychain. Delete \u{201C}\(names.joined(separator: "\u{201D} and \u{201C}"))\u{201D} in Keychain Access."
    }

    func disconnectPlane() async {
        guard live else { return say("This is the demo, so nothing changed") }
        planeTurn += 1
        disconnects += 1
        defaults.removeObject(forKey: workspaceKey)
        plane = nil; planeUser = nil; tickets = []; states = [:]; statesRead = [:]; ticketError = nil; loadedTickets = false; planeKey = .idle
        let older = older?.keychain
        let left = try? await onKeychain { k in
            [k, older].compactMap { $0 }.filter { do { try $0.delete(); return false } catch { return true } }.map(\.service)
        }
        say(left == [] ? "Plane disconnected" : Self.stillThere(left ?? []))
    }

    /// Runs keychain work off the main thread, since macOS may show a prompt, and one at a time.
    private func onKeychain<T: Sendable>(_ body: @escaping @Sendable (Keychain) throws -> T) async throws -> T {
        let keychain = keychain, before = keychainWork
        let job = Task.detached { await before?.value; return try body(keychain) }
        keychainWork = Task { _ = await job.result }
        return try await job.value
    }

    func refreshTickets(ifOlderThan age: TimeInterval = 0) async {
        guard live, let plane, isOld(lastTickets, age) else { return }
        lastTickets = now()
        planeTurn += 1
        let turn = planeTurn
        do {
            let user: String
            if let known = planeUser { user = known } else { user = try await plane.myID() }
            guard turn == planeTurn else { return }
            planeUser = user
            let found = try await plane.openTickets(assignee: user)
            guard turn == planeTurn else { return }
            tickets = found
            ticketError = nil
        } catch {
            guard turn == planeTurn else { return }
            ticketError = error.localizedDescription
        }
        loadedTickets = true
        await loadStates()
    }

    private func loadStates() async {
        guard let plane else { return }
        for project in Set(tickets.map(\.projectID)) where Date.now.timeIntervalSince(statesRead[project] ?? .distantPast) > 900 {
            guard let found = try? await plane.states(project: project), self.plane?.workspace == plane.workspace else { continue }
            states[project] = found
            statesRead[project] = .now
        }
    }

    func move(_ t: Ticket, to s: TicketState) async {
        guard let plane else { return }
        planeTurn += 1  // A list asked for before the move would show the old state.
        await work(t.id, done: "\(t.key) moved to \(s.name)") {
            do { try await plane.move(t, to: s) } catch { self.statesRead[t.projectID] = nil; throw error }
        }
        await refreshTickets()
    }

    func refreshServers() async {
        guard live else { return }
        async let containers = findContainers()
        do {
            let processes = try await findProcesses(saved)
            if let now = await containers { lastContainers = now }  // Too slow to answer: keep the last list.
            servers = Servers.merge(running: processes + lastContainers, saved: saved)
            for s in servers where s.isOn { starting[s.id] = nil }
            serverError = nil
        } catch { serverError = error.localizedDescription }
        loadedServers = true
    }

    /// True when the author pushed after you opened a pull request you were asked to review.
    func changedSinceOpened(_ pr: PullRequest) -> Bool {
        pr.reason == .reviewRequested && opened[pr.id].map { $0.sha != pr.headSHA } ?? false
    }

    func openPR(_ pr: PullRequest) {
        opened[pr.id] = Opened(sha: pr.headSHA, seen: now())
        saveOpened()
        open(pr.url, .github)
    }

    private func saveOpened() {
        if live { defaults.set(try? JSONEncoder().encode(opened), forKey: openedKey) }
    }

    func approve(_ pr: PullRequest) async {
        await work(pr.id, done: "Approved #\(pr.number)") {
            try await self.sendApproval(pr)
            self.approved[pr.id] = (pr.headSHA, self.now())
            self.prs.removeAll { $0.id == pr.id }
        }
        await refreshPRs()
    }

    func toggle(_ s: Server) async {
        if s.isOn { await stop([s]) } else { await start(s) }
    }

    /// Stays busy until the port opens, so a slow server is not started twice.
    private func start(_ s: Server) async {
        guard let saved = s.saved else { return }
        await work(s.id, done: "\(s.name) is running") {
            if let other = s.blockedBy { throw ShellError("Port \(saved.port) is used by \(other)") }
            if let p = self.starting[s.id], p.isRunning {
                throw ShellError("\(s.name) is still starting (process \(p.processIdentifier)). See its log.")
            }
            let before = Set(self.lastContainers.map(\.id))
            let process = try self.launch(saved)
            self.starting[s.id] = process
            for _ in 0..<self.startChecks.count {
                try await Task.sleep(for: self.startChecks.pause)
                await self.refreshServers()
                self.adopt(self.lastContainers.first { $0.ports.contains(saved.port) && !before.contains($0.id) }, for: saved)
                if self.servers.contains(where: { $0.id == s.id && $0.isOn }) { return }
                if !process.isRunning && process.terminationStatus != 0 { throw ShellError("\(s.name) stopped right away. See its log.") }
            }
            guard process.isRunning else { throw ShellError("\(s.name) ended without opening port \(saved.port). See its log.") }
            throw ShellError("\(s.name) has not opened port \(saved.port) yet. See its log.")
        }
    }

    /// The port was free before the command ran, so a new container on it belongs to this server.
    private func adopt(_ box: Server?, for s: SavedServer) {
        guard let box, let i = saved.firstIndex(where: { $0.id == s.id }), saved[i].container != box.name,
              servers.contains(where: { $0.id == s.id.uuidString && !$0.isOn }) else { return }
        saved[i].container = box.name
        defaults.set(try? JSONEncoder().encode(saved), forKey: key)
        servers = Servers.merge(running: servers.filter { $0.saved == nil }, saved: saved)
    }

    /// Stops only the servers it is given, and reports every one that did not stop.
    func stop(_ list: [Server]) async {
        let todo = list.filter { $0.isOn && !busy.contains($0.id) }
        guard !todo.isEmpty else { return }
        busy.formUnion(todo.map(\.id))
        var problems: [String] = []
        if live {
            await withTaskGroup(of: String?.self) { g in
                for s in todo {
                    g.addTask { do { try await Servers.stop(s); return nil } catch { return error.localizedDescription } }
                }
                for await p in g { if let p { problems.append(p) } }
            }
        }
        await refreshServers()
        busy.subtract(todo.map(\.id))
        say(problems.isEmpty ? (todo.count == 1 ? "\(todo[0].name) stopped" : "\(todo.count) servers stopped") : problems.joined(separator: ". "))
    }

    private func work(_ id: String, done: String, _ body: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        do { if live { try await body() }; say(done) } catch { say(error.localizedDescription) }
    }

    /// Shows a line in the footer for a while. Problems can be long, so they stay longer.
    private func say(_ text: String, undo: String? = nil) {
        message = text
        undoID = undo
        messageTurn += 1
        let turn = messageTurn
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(text.count > 40 ? 20 : 10))
            guard let self, self.messageTurn == turn else { return }
            self.message = nil
            self.undoID = nil
        }
    }

    func links(_ kind: LinkKind) -> LinkChoice { linkChoices[kind.rawValue] ?? LinkChoice() }

    func setLinks(_ kind: LinkKind, _ choice: LinkChoice) {
        linkChoices[kind.rawValue] = choice
        if live { defaults.set(try? JSONEncoder().encode(linkChoices), forKey: linksKey) }
    }

    func open(_ url: URL, _ kind: LinkKind) {
        if let note = openURL(url, links(kind)) { say(note) }
    }

    func ignore(_ id: String, title: String) {
        ignored.add(id, title: title)
        say("Ignored", undo: id)
        saveIgnored()
    }

    func unignore(_ id: String) {
        ignored.remove(id)
        say("Back on the list")
        saveIgnored()
    }

    private func saveIgnored() {
        if live { defaults.set(try? JSONEncoder().encode(ignored), forKey: ignoredKey) }
    }

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setOpensAtLogin(_ on: Bool) {
        guard live else { return say("This is the demo, so nothing changed") }
        objectWillChange.send()
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on && SMAppService.mainApp.status == .requiresApproval {
                say("Allow Kip in System Settings to finish")
                SMAppService.openSystemSettingsLoginItems()
            } else { say(on ? "Kip will open at login" : "Kip will not open at login") }
        } catch { say("Could not change login setting: \(error.localizedDescription)") }
    }

    func save(_ s: SavedServer) {
        if let i = saved.firstIndex(where: { $0.id == s.id }) { saved[i] = s } else { saved.append(s) }
        persist()
    }

    func forget(_ s: SavedServer) { saved.removeAll { $0.id == s.id }; persist() }

    private func persist() {
        guard live else { return servers = Servers.merge(running: servers.filter { $0.saved == nil }, saved: saved) }
        defaults.set(try? JSONEncoder().encode(saved), forKey: key)
        Task { await refreshServers() }
    }
}
