import AppKit
import PerchCore

@MainActor
final class Store: ObservableObject {
    @Published var prs: [PullRequest] = []
    @Published var servers: [Server] = []
    @Published var prError: String?
    @Published var serverError: String?
    @Published var message: String?
    @Published var loadedPRs = false
    @Published var loadedServers = false
    @Published var busy: Set<String> = []
    @Published private(set) var saved: [SavedServer] = []

    private var lastPRs = Date.distantPast
    private var fetchingPRs = false
    private let key = "savedServers"

    init(live: Bool = true) {
        guard live else { return }
        if let data = UserDefaults.standard.data(forKey: key) {
            saved = (try? JSONDecoder().decode([SavedServer].self, from: data)) ?? []
        }
        // Keeps the menu bar count fresh while the panel is closed.
        Task { [weak self] in
            while let self { await self.refreshPRs(); try? await Task.sleep(for: .seconds(180)) }
        }
    }

    /// Runs for as long as the panel is open.
    func watch() async {
        if Date.now.timeIntervalSince(lastPRs) > 30 { Task { await refreshPRs() } }
        while !Task.isCancelled {
            await refreshServers()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func refreshPRs() async {
        guard !fetchingPRs else { return }
        fetchingPRs = true
        defer { fetchingPRs = false }
        do { prs = try await GitHub.fetch(); prError = nil; lastPRs = .now }
        catch { prError = error.localizedDescription }
        loadedPRs = true
    }

    func refreshServers() async {
        async let containers = Servers.containers()
        do {
            let processes = try await Servers.processes()
            servers = Servers.merge(running: processes + (await containers), saved: saved)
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
        let on = servers.filter(\.isOn)
        await withTaskGroup(of: Void.self) { g in for s in on { g.addTask { await self.toggle(s) } } }
    }

    private func work(_ id: String, done: String, _ body: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        do { try await body(); message = done } catch { message = error.localizedDescription }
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
