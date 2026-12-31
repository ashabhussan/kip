import AppKit
import PerchCore
import ServiceManagement

@MainActor
final class Store: ObservableObject {
    @Published var prs: [PullRequest] = []
    @Published var servers: [Server] = []
    @Published var prError: String?
    @Published var serverError: String?
    @Published var message: String?
    @Published var tickets: [Ticket] = []
    @Published var ticketError: String?
    @Published var loadedTickets = false
    @Published var states: [String: [TicketState]] = [:]
    @Published var plane: Plane?
    @Published var loadedPRs = false
    @Published var loadedServers = false
    @Published var busy: Set<String> = []
    @Published private(set) var saved: [SavedServer] = []
    @Published private(set) var ignored = IgnoreList()
    @Published private(set) var undoID: String?
    @Published private var linkChoices: [String: LinkChoice] = [:]

    var shownPRs: [PullRequest] { prs.filter { !ignored.contains($0.ignoreID) } }
    var shownTickets: [Ticket] { tickets.filter { !ignored.contains($0.ignoreID) } }
    var shownServers: [Server] { servers.filter { !ignored.contains($0.ignoreID) } }

    private var lastPRs = Date.distantPast
    private var fetchingPRs = false
    private let key = "savedServers"
    private let ignoredKey = "ignored"
    private let linksKey = "links"
    private let live: Bool
    private let workspaceKey = "planeWorkspace"
    private let keychain = Keychain(service: "local.perch.plane")
    private var planeUser: String?
    private var lastTickets = Date.distantPast

    init(live: Bool = true) {
        self.live = live
        guard live else { return }
        if let data = UserDefaults.standard.data(forKey: ignoredKey) {
            ignored = (try? JSONDecoder().decode(IgnoreList.self, from: data)) ?? IgnoreList()
        }
        if let data = UserDefaults.standard.data(forKey: key) {
            saved = (try? JSONDecoder().decode([SavedServer].self, from: data)) ?? []
        }
        if let data = UserDefaults.standard.data(forKey: linksKey) {
            linkChoices = (try? JSONDecoder().decode([String: LinkChoice].self, from: data)) ?? [:]
        }
        // Keeps the menu bar count fresh while the panel is closed.
        Task { [weak self] in
            await self?.loadPlane()
            while let self {
                async let prs: Void = self.refreshPRs()
                async let tickets: Void = self.refreshTickets()
                _ = await (prs, tickets)
                try? await Task.sleep(for: .seconds(180))
            }
        }
    }

    /// Runs for as long as the panel is open.
    func watch() async {
        guard live else { return }
        if Date.now.timeIntervalSince(lastPRs) > 30 { Task { await refreshPRs() } }
        if Date.now.timeIntervalSince(lastTickets) > 30 { Task { await refreshTickets() } }
        while !Task.isCancelled {
            await refreshServers()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func refreshPRs() async {
        guard live, !fetchingPRs else { return }
        fetchingPRs = true
        defer { fetchingPRs = false }
        do { let found = try await GitHub.fetch(); prs = found.prs; prError = found.warning; lastPRs = .now }
        catch { prError = error.localizedDescription }
        loadedPRs = true
    }

    /// Reading the keychain can show a macOS prompt, so keep it off the main thread.
    private func loadPlane() async {
        guard let workspace = UserDefaults.standard.string(forKey: workspaceKey) else { return }
        let keychain = keychain
        guard let secret = await Task.detached(operation: { keychain.read() }).value else { return }
        plane = Plane(workspace: workspace, key: secret)
    }

    /// Checks the key with Plane first, so a wrong one is never saved.
    func connect(workspace: String, key: String) async throws {
        let p = Plane(workspace: workspace, key: key)
        let user = try await p.myID()
        let found = try await p.openTickets(assignee: user)
        try keychain.write(key.trimmingCharacters(in: .whitespacesAndNewlines))
        UserDefaults.standard.set(p.workspace, forKey: workspaceKey)
        plane = p; planeUser = user; tickets = found; ticketError = nil; loadedTickets = true; lastTickets = .now
        await loadStates()
    }

    func disconnectPlane() {
        try? keychain.delete()
        UserDefaults.standard.removeObject(forKey: workspaceKey)
        plane = nil; planeUser = nil; tickets = []; states = [:]; ticketError = nil; loadedTickets = false
    }

    func refreshTickets() async {
        guard live, let plane else { return }
        lastTickets = .now
        do {
            if planeUser == nil { planeUser = try await plane.myID() }
            guard let user = planeUser else { return }
            let found = try await plane.openTickets(assignee: user)
            guard self.plane != nil else { return }  // Disconnected while waiting.
            tickets = found
            ticketError = nil
        } catch { ticketError = error.localizedDescription }
        loadedTickets = true
        await loadStates()
    }

    private func loadStates() async {
        guard let plane else { return }
        for project in Set(tickets.map(\.projectID)) where states[project] == nil {
            if let found = try? await plane.states(project: project) { states[project] = found }
        }
    }

    func move(_ t: Ticket, to s: TicketState) async {
        guard let plane else { return }
        await work(t.id, done: "\(t.key) moved to \(s.name)") { try await plane.move(t, to: s) }
        await refreshTickets()
    }

    func refreshServers() async {
        guard live else { return }
        async let containers = Servers.containers()
        do {
            let processes = try await Servers.processes(saved: saved)
            servers = Servers.merge(running: processes + (await containers ?? []), saved: saved)
            serverError = nil
        } catch { serverError = error.localizedDescription }
        loadedServers = true
    }

    func approve(_ pr: PullRequest) async {
        await work(pr.id, done: "Approved #\(pr.number)") {
            try await GitHub.approve(pr)
            self.prs.removeAll { $0.id == pr.id }
        }
        await refreshPRs()
    }

    func toggle(_ s: Server) async {
        await work(s.id, done: "\(s.name) \(s.isOn ? "stopped" : "is starting")") {
            if s.isOn { try await Servers.stop(s) } else if let saved = s.saved { try Servers.start(saved) }
            try? await Task.sleep(for: .seconds(1.5))
        }
        await refreshServers()
    }

    func stopAll() async {
        let on = shownServers.filter(\.isOn)  // Never stop something you cannot see.
        await withTaskGroup(of: Void.self) { g in for s in on { g.addTask { await self.toggle(s) } } }
    }

    private func work(_ id: String, done: String, _ body: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        undoID = nil
        do { if live { try await body() }; message = done } catch { message = error.localizedDescription }
    }

    func links(_ kind: LinkKind) -> LinkChoice { linkChoices[kind.rawValue] ?? LinkChoice() }

    func setLinks(_ kind: LinkKind, _ choice: LinkChoice) {
        linkChoices[kind.rawValue] = choice
        if live { UserDefaults.standard.set(try? JSONEncoder().encode(linkChoices), forKey: linksKey) }
    }

    func open(_ url: URL, _ kind: LinkKind) {
        if let note = Links.open(url, links(kind)) { undoID = nil; message = note }
    }

    func ignore(_ id: String, title: String) {
        ignored.add(id, title: title)
        undoID = id
        message = "Ignored"
        saveIgnored()
    }

    func unignore(_ id: String) {
        ignored.remove(id)
        undoID = nil
        message = "Back on the list"
        saveIgnored()
    }

    private func saveIgnored() {
        if live { UserDefaults.standard.set(try? JSONEncoder().encode(ignored), forKey: ignoredKey) }
    }

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setOpensAtLogin(_ on: Bool) {
        objectWillChange.send()
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on && SMAppService.mainApp.status == .requiresApproval {
                message = "Allow Perch in System Settings to finish"
                SMAppService.openSystemSettingsLoginItems()
            } else { message = on ? "Perch will open at login" : "Perch will not open at login" }
        } catch { message = "Could not change login setting: \(error.localizedDescription)" }
    }

    func save(_ s: SavedServer) {
        if let i = saved.firstIndex(where: { $0.id == s.id }) { saved[i] = s } else { saved.append(s) }
        persist()
    }

    func forget(_ s: SavedServer) { saved.removeAll { $0.id == s.id }; persist() }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: key)
        Task { await refreshServers() }
    }
}
