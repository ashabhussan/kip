import Foundation

public struct SavedServer: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var folder: String
    public var command: String
    public var port: Int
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

    public init(id: String, name: String, ports: [Int], memoryMB: Int? = nil, folder: String? = nil,
                kind: Kind, crashing: Bool = false, saved: SavedServer? = nil) {
        self.id = id; self.name = name; self.ports = ports; self.memoryMB = memoryMB; self.folder = folder
        self.kind = kind; self.crashing = crashing; self.saved = saved
    }

    public var isOn: Bool { kind != .stopped }
    public var isContainer: Bool { if case .container = kind { true } else { false } }

    public var detail: String {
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

    public static func parseMemory(_ text: String) -> [Int32: Int] {
        var out: [Int32: Int] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2, let pid = Int32(parts[0]), let kb = Int(parts[1]) { out[pid] = kb / 1024 }
        }
        return out
    }

    public static func parseContainers(_ text: String) -> [Server] {
        struct Row: Decodable { let ID, Names, Ports, State: String }
        return text.split(separator: "\n").compactMap { line in
            guard let row = try? JSONDecoder().decode(Row.self, from: Data(line.utf8)) else { return nil }
            // "0.0.0.0:5433->5432/tcp, [::]:5433->5432/tcp" holds host port 5433 twice.
            let ports = row.Ports.components(separatedBy: ", ").compactMap { part -> Int? in
                guard let arrow = part.range(of: "->") else { return nil }
                return part[..<arrow.lowerBound].split(separator: ":").last.flatMap { Int($0) }
            }
            return Server(id: "docker-\(row.ID)", name: row.Names, ports: Array(Set(ports)).sorted(),
                          kind: .container(id: row.ID), crashing: row.State == "restarting")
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

    /// Puts saved servers together with what is running, matching on port.
    public static func merge(running: [Server], saved: [SavedServer]) -> [Server] {
        var rest = running
        let known = saved.map { s -> Server in
            guard let i = rest.firstIndex(where: { $0.ports.contains(s.port) }) else {
                return Server(id: s.id.uuidString, name: s.name, ports: [s.port], folder: s.folder, kind: .stopped, saved: s)
            }
            let r = rest.remove(at: i)
            return Server(id: s.id.uuidString, name: s.name, ports: r.ports, memoryMB: r.memoryMB, folder: s.folder,
                          kind: r.kind, crashing: r.crashing, saved: s)
        }
        return known + rest.sorted { ($0.crashing ? 0 : 1, $0.name) < ($1.crashing ? 0 : 1, $1.name) }
    }

    public static func processes() async throws -> [Server] {
        let all = parseListeners(try await Shell.run("lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-u", "\(getuid())", "-Fpcn"], okCodes: [0, 1]))
        guard !all.isEmpty else { return [] }
        let pids = all.map { String($0.pid) }.joined(separator: ",")
        let folders = parseFolders(try await Shell.run("lsof", ["-a", "-p", pids, "-d", "cwd", "-Fpn"], okCodes: [0, 1]))
        let memory = parseMemory(try await Shell.run("ps", ["-o", "pid=,rss=", "-p", pids], okCodes: [0, 1]))
        let home = NSHomeDirectory()
        return all.filter { isDevServer(command: $0.command, cwd: folders[$0.pid], home: home) }.map { l in
            let folder = folders[l.pid]
            let isProject = folder?.hasPrefix(home + "/") ?? false
            return Server(id: "pid-\(l.pid)", name: isProject ? name(folder: folder!) : l.command, ports: l.ports,
                          memoryMB: memory[l.pid], folder: isProject ? folder : nil, kind: .process(pid: l.pid))
        }
    }

    /// Docker is optional: not installed or not running just means no containers.
    public static func containers() async -> [Server] {
        guard let text = try? await Shell.run("docker", ["ps", "--format", "{{json .}}"], timeout: 6) else { return [] }
        return parseContainers(text)
    }

    public static func stop(_ server: Server) async throws {
        switch server.kind {
        case .stopped: return
        case .container(let id): _ = try await Shell.run("docker", ["stop", id], timeout: 40)
        case .process(let pid):
            // The list can be a few seconds old, and macOS reuses process ids. Only signal a process
            // that still listens on the port we showed.
            let now = parseListeners(try await Shell.run("lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", "\(pid)", "-Fpcn"], okCodes: [0, 1]))
            guard let l = now.first, !Set(l.ports).isDisjoint(with: server.ports) else { return }
            guard kill(pid, SIGTERM) == 0 else { throw ShellError("macOS refused to stop \(server.name)") }
        }
    }

    public static func logFile(_ s: SavedServer) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Perch/\(s.id.uuidString).log")
    }

    /// Runs the command you saved in your own login shell, so nvm and pnpm work as in Terminal.
    /// The server keeps running if Perch quits.
    public static func start(_ s: SavedServer) throws {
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
