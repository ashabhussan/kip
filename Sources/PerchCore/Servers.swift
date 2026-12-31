import Foundation

public struct SavedServer: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var folder: String
    public var command: String
    public var port: Int
    /// The container its command was seen to start, for commands such as "make db" that do not mention Docker.
    public var container: String?
    public init(name: String, folder: String, command: String, port: Int) {
        self.name = name; self.folder = folder; self.command = command; self.port = port
    }
}

public struct Server: Identifiable, Equatable {
    public enum Kind: Equatable { case process(pid: Int32), container(id: String), stopped }
    public let id: String
    public let name: String
    public let ports: [Int]
    public let memoryMB: Int?
    public let folder: String?
    public let kind: Kind
    public let crashing: Bool
    public let saved: SavedServer?
    /// Where it runs, even outside your home folder. Used to match saved servers.
    let workingFolder: String?
    /// False for a program that is only listed because it uses a saved server's port.
    let recognized: Bool
    /// True for a program that only passes a port on, such as Colima's. Stopping it would stop every container.
    let forwards: Bool
    /// The port to open in a browser. Databases have none.
    public let webPort: Int?
    /// For a stopped server, what is using its port.
    public let blockedBy: String?

    public init(id: String, name: String, ports: [Int], memoryMB: Int? = nil, folder: String? = nil,
                kind: Kind, crashing: Bool = false, saved: SavedServer? = nil, workingFolder: String? = nil,
                recognized: Bool = true, forwards: Bool = false, webPort: Int? = nil, blockedBy: String? = nil) {
        self.forwards = forwards
        self.workingFolder = workingFolder; self.recognized = recognized; self.webPort = webPort; self.blockedBy = blockedBy
        self.id = id; self.name = name; self.ports = ports; self.memoryMB = memoryMB; self.folder = folder
        self.kind = kind; self.crashing = crashing; self.saved = saved
    }

    public var isOn: Bool { kind != .stopped }
    public var isContainer: Bool { if case .container = kind { true } else { false } }

    public var detail: String {
        if let blockedBy, let port = ports.first { return "Stopped, port \(port) is used by \(blockedBy)" }
        if crashing { return "Docker, keeps crashing and restarting" }
        let port = ports.isEmpty ? nil : (ports.count == 1 ? "port " : "ports ") + ports.map(String.init).joined(separator: ", ")
        switch kind {
        case .stopped: return ["Stopped", port].compactMap { $0 }.joined(separator: ", ")
        case .container: return ["Docker", port].compactMap { $0 }.joined(separator: ", ")
        case .process:
            let text = [port, memoryMB.map { "\($0) MB" }].compactMap { $0 }.joined(separator: ", ")
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }
}

public struct Listener: Equatable {
    public let pid: Int32
    public let command: String
    public var ports: [Int]
}

public enum Servers {
    /// Runtimes that count as a dev server when they run from a project folder.
    static let runtimes = ["node", "bun", "deno", "python", "ruby", "php", "java", "go", "air", "uvicorn", "gunicorn", "next-server", "workerd", "beam.smp"]
    /// Databases count wherever they run from.
    static let databases = ["postgres", "mongod", "redis-ser", "mysqld"]

    /// Programs that hold a port for a container, a virtual machine or another computer.
    static let forwarders = ["limactl", "colima", "ssh", "com.docke", "docker", "orbstack", "vpnkit", "gvproxy", "qemu", "podman", "rancher"]

    static func isForwarder(_ command: String) -> Bool { forwarders.contains(where: command.lowercased().hasPrefix) }

    public static func isDevServer(command: String, cwd: String?, home: String) -> Bool {
        let c = command.lowercased()
        if databases.contains(where: c.hasPrefix) { return true }
        // Exact match, or a version suffix such as python3.12, so "goland" is not "go".
        let known = runtimes.contains { r in
            c.hasPrefix(r) && c.dropFirst(r.count).allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
        }
        guard known, let cwd, cwd.hasPrefix(home + "/") else { return false }
        let inside = cwd.dropFirst(home.count + 1)
        return !inside.hasPrefix("Library/") && !inside.hasPrefix(".")
    }

    /// Reads `lsof -F pcn` output: one letter of field name, then its value, on each line.
    public static func parseListeners(_ text: String) -> [Listener] {
        var found: [Listener] = []
        var pid: Int32?
        for line in text.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value)
            case "c": if let pid { found.append(Listener(pid: pid, command: value, ports: [])) }
            case "n":
                guard !found.isEmpty, let port = value.split(separator: ":").last.flatMap({ Int($0) }) else { continue }
                if !found[found.count - 1].ports.contains(port) { found[found.count - 1].ports.append(port) }
            default: break
            }
        }
        return found.map { var l = $0; l.ports.sort(); return l }
    }

    public static func parseFolders(_ text: String) -> [Int32: String] {
        var out: [Int32: String] = [:]
        var pid: Int32?
        for line in text.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) }
            if line.first == "n", let pid { out[pid] = String(line.dropFirst()) }
        }
        return out
    }

    public static func parseContainers(_ text: String) -> [Server] {
        struct Row: Decodable { let ID, Names, Ports, State: String; let Labels: String? }
        return text.split(separator: "\n").compactMap { line in
            guard let row = try? JSONDecoder().decode(Row.self, from: Data(line.utf8)) else { return nil }
            // "0.0.0.0:5433->5432/tcp, [::]:5433->5432/tcp" holds host port 5433 twice.
            let ports = row.Ports.components(separatedBy: ", ").flatMap { part -> [Int] in
                // Neighbouring ports come as a range: "0.0.0.0:9000-9001->9000-9001/tcp".
                guard let arrow = part.range(of: "->"), let host = part[..<arrow.lowerBound].split(separator: ":").last else { return [] }
                let ends = host.split(separator: "-").compactMap { Int($0) }
                guard let low = ends.first, let high = ends.last, low <= high, high <= 65_535 else { return [] }
                return Array(low...high)
            }
            let mark = "com.docker.compose.project.working_dir="
            let folder = row.Labels?.components(separatedBy: ",").first { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)) }
            return Server(id: "docker-\(row.ID)", name: row.Names, ports: Array(Set(ports)).sorted(),
                          kind: .container(id: row.ID), crashing: row.State == "restarting", workingFolder: folder)
        }
    }

    /// "web" inside a monorepo says little, so keep the repo name with it.
    public static func name(folder: String) -> String {
        let parts = folder.split(separator: "/").map(String.init)
        guard let last = parts.last else { return folder }
        if parts.count >= 3, ["apps", "packages", "services"].contains(parts[parts.count - 2]) {
            return "\(parts[parts.count - 3]) \(last)"
        }
        return last
    }

    /// True when `folder` is `root` or inside it, after following links and "~".
    static func isInside(_ folder: String, _ root: String) -> Bool {
        func clean(_ p: String) -> String {
            URL(fileURLWithPath: NSString(string: p).expandingTildeInPath).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let f = clean(folder), r = clean(root)
        return f == r || f.hasPrefix(r == "/" ? r : r + "/")
    }

    /// The port alone is not enough: most projects use 3000. The folder has to fit too.
    static func fits(_ r: Server, _ s: SavedServer) -> Bool {
        guard r.ports.contains(s.port), !r.forwards else { return false }
        if r.isContainer, r.name == s.container { return true }
        if let folder = r.workingFolder {
            // One Compose file at the top of a project often serves the folders inside it.
            if r.isContainer, isInside(s.folder, folder), !isInside(NSHomeDirectory(), folder) { return true }
            // A home folder as the saved folder says nothing, so there it has to be exact.
            return isInside(folder, s.folder) && (!isInside(NSHomeDirectory(), s.folder) || isInside(s.folder, folder))
        }
        // A container started without Compose has no folder. Believe it only if the command uses Docker,
        // or if Perch saw the command start it, above.
        return r.isContainer ? s.command.contains("docker") : true
    }

    /// Puts saved servers together with what is running.
    public static func merge(running: [Server], saved: [SavedServer]) -> [Server] {
        // Containers first: a forwarder holds the same port, and the container is the real answer.
        let running = running.filter(\.isContainer) + running.filter { !$0.isContainer }
        var rest = running
        let known = saved.map { s -> Server in
            if let i = rest.firstIndex(where: { fits($0, s) }) {
                let r = rest.remove(at: i)
                return Server(id: s.id.uuidString, name: s.name, ports: r.ports, memoryMB: r.memoryMB, folder: s.folder,
                              kind: r.kind, crashing: r.crashing, saved: s, webPort: s.port)
            }
            return Server(id: s.id.uuidString, name: s.name, ports: [s.port], folder: s.folder, kind: .stopped, saved: s,
                          blockedBy: running.first { $0.ports.contains(s.port) }?.name)
        }
        // Something unknown on a saved port was only kept to compare. It is not ours to show or stop.
        return known + rest.filter(\.recognized).sorted { ($0.crashing ? 0 : 1, $0.name) < ($1.crashing ? 0 : 1, $1.name) }
    }

    struct ProcessInfoRow: Equatable { let parent: Int32, memoryMB: Int, args: String }

    /// Reads `ps -o pid=,ppid=,rss=,args=`.
    static func parseProcesses(_ text: String) -> [Int32: ProcessInfoRow] {
        var out: [Int32: ProcessInfoRow] = [:]
        for line in text.split(separator: "\n") {
            let p = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard p.count >= 3, let pid = Int32(p[0]), let parent = Int32(p[1]), let kb = Int(p[2]) else { continue }
            out[pid] = ProcessInfoRow(parent: parent, memoryMB: kb / 1024, args: p.count > 3 ? String(p[3]) : "")
        }
        return out
    }

    /// Workers share their parent's port. Only the parent can stop them all, so keep that one.
    static func withoutWorkers(_ all: [Listener], _ info: [Int32: ProcessInfoRow]) -> [Listener] {
        let ports = Dictionary(all.map { ($0.pid, Set($0.ports)) }) { a, b in a.union(b) }
        return all.filter { l in
            var pid = info[l.pid]?.parent, steps = 0
            while let p = pid, p > 1, steps < 20 {
                if let shared = ports[p], shared.isSuperset(of: l.ports) { return false }
                pid = info[p]?.parent
                steps += 1
            }
            return true
        }
    }

    private static func listeners() async throws -> [Listener] {
        parseListeners(try await Shell.run("lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-u", "\(getuid())", "-Fpcn"], okCodes: [0, 1]))
    }

    private static func processTable() async throws -> [Int32: ProcessInfoRow] {
        parseProcesses(try await Shell.run("ps", ["-axww", "-o", "pid=,ppid=,rss=,args="]))
    }

    /// `saved` keeps servers that would not be recognised by themselves, such as a compiled program.
    public static func processes(saved: [SavedServer] = []) async throws -> [Server] {
        async let table = processTable()
        let info = try await table
        let all = withoutWorkers(try await listeners(), info)
        guard !all.isEmpty else { return [] }
        let pids = all.map { String($0.pid) }.joined(separator: ",")
        let folders = parseFolders(try await Shell.run("lsof", ["-a", "-p", pids, "-d", "cwd", "-Fpn"], okCodes: [0, 1]))
        let home = NSHomeDirectory(), savedPorts = Set(saved.map(\.port))
        return all.compactMap { l in
            let folder = folders[l.pid]
            let recognized = isDevServer(command: l.command, cwd: folder, home: home)
            guard recognized || !savedPorts.isDisjoint(with: l.ports) else { return nil }
            let forwards = isForwarder(l.command)
            let isProject = !forwards && folder?.hasPrefix(home + "/") ?? false
            let isDatabase = databases.contains(where: l.command.lowercased().hasPrefix)
            return Server(id: "pid-\(l.pid)", name: isProject ? name(folder: folder!) : l.command, ports: l.ports,
                          memoryMB: info[l.pid]?.memoryMB, folder: isProject ? folder : nil, kind: .process(pid: l.pid),
                          workingFolder: folder, recognized: recognized && !forwards, forwards: forwards, webPort: isDatabase ? nil : l.ports.first)
        }
    }

    /// Stop must never reach another machine, so only a Docker running on this Mac counts.
    private static func dockerIsLocal() async throws -> Bool {
        let host = try await Shell.run("docker", ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], timeout: 6)
        return host.hasPrefix("unix://")
    }

    /// No Docker, or none running, means no containers. Nil means Docker was too slow to say.
    public static func containers() async -> [Server]? {
        do {
            guard try await dockerIsLocal() else { return [] }
            return parseContainers(try await Shell.run("docker", ["ps", "--format", "{{json .}}"], timeout: 6))
        } catch { return (error as? ShellError)?.timedOut == true ? nil : [] }
    }

    /// A watcher starts its server again, so it has to stop too.
    static func isWatcher(_ args: String) -> Bool {
        let words = args.split(separator: " ")
        return words.contains { $0 == "--watch" || $0 == "--reload" || $0.hasPrefix("--watch-path") }
            || words.prefix(2).contains { ["nodemon", "air", "watchexec"].contains($0.split(separator: "/").last.map(String.init) ?? "") }
    }

    /// Returns once the server is really gone, and throws if it is not.
    public static func stop(_ server: Server, patience: TimeInterval = 8) async throws {
        switch server.kind {
        case .stopped: return
        case .container(let id):
            guard try await dockerIsLocal() else { throw ShellError("Docker now points at another machine, so nothing was stopped") }
            _ = try await Shell.run("docker", ["stop", id], timeout: 40)
        case .process(let pid):
            // The list can be a few seconds old, and macOS reuses process ids. Only signal a process
            // that still listens on the port we showed.
            guard let l = try await listeners().first(where: { $0.pid == pid }), !Set(l.ports).isDisjoint(with: server.ports) else { return }
            guard !isForwarder(l.command) else { throw ShellError("\(l.command) serves other programs too, so Perch will not stop it") }
            let info = try await processTable()
            if let parent = info[pid]?.parent, parent > 1, let row = info[parent], isWatcher(row.args),
               info.values.filter({ $0.parent == parent }).count == 1 { kill(parent, SIGTERM) }
            guard kill(pid, SIGTERM) == 0 || errno == ESRCH else { throw ShellError("macOS refused to stop \(server.name)") }

            let end = Date.now.addingTimeInterval(patience)
            while try await listeners().contains(where: { $0.pid == pid }) {
                guard Date.now < end else { throw ShellError("\(server.name) was asked to stop but is still running") }
                try await Task.sleep(for: .milliseconds(300))
            }
            // Homebrew services and process managers bring a server back at once.
            try await Task.sleep(for: .seconds(1))
            let wanted = Set(l.ports)
            if try await listeners().contains(where: { !wanted.isDisjoint(with: $0.ports) && $0.command == l.command }) {
                throw ShellError("\(server.name) stopped, but another program started it again")
            }
        }
    }

    public static func logFile(_ s: SavedServer) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Perch/\(s.id.uuidString).log")
    }

    /// Runs the command you saved in your own login shell, so nvm and pnpm work as in Terminal.
    /// The server keeps running if Perch quits.
    @discardableResult
    public static func start(_ s: SavedServer) throws -> Process {
        let folder = NSString(string: s.folder).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else {
            throw ShellError("Folder not found: \(s.folder)")
        }
        let log = logFile(s)
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let out = try FileHandle(forWritingTo: log)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-l", "-i", "-c", s.command]
        p.currentDirectoryURL = URL(fileURLWithPath: folder)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        try p.run()
        return p
    }

    /// Guesses the start command from package.json and the lockfile nearest above it.
    public static func guessCommand(folder: String) -> String {
        struct Pkg: Decodable { let scripts: [String: String]? }
        let dir = URL(fileURLWithPath: folder)
        guard let data = try? Data(contentsOf: dir.appending(path: "package.json")),
              let scripts = (try? JSONDecoder().decode(Pkg.self, from: data))?.scripts,
              let script = ["dev", "start"].first(where: { scripts[$0] != nil }) else { return "" }
        let locks = [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"), ("bun.lockb", "bun"), ("package-lock.json", "npm")]
        var at = dir
        while at.path != "/" {
            for (file, tool) in locks where FileManager.default.fileExists(atPath: at.appending(path: file).path) {
                return "\(tool) run \(script)"
            }
            at.deleteLastPathComponent()
        }
        return "npm run \(script)"
    }
}
