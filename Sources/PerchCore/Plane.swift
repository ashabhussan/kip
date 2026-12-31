import Foundation

public struct TicketState: Decodable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let group: String
    public init(id: String, name: String, group: String) { self.id = id; self.name = name; self.group = group }
}

public struct Ticket: Decodable, Identifiable, Equatable {
    public let id: String
    public let key: String
    public let title: String
    public let priority: String
    public let due: String?
    public let projectID: String
    public let state: TicketState

    enum CodingKeys: String, CodingKey {
        case id, priority, state, key = "identifier", title = "name", due = "target_date", projectID = "project_id"
    }

    public init(id: String, key: String, title: String, priority: String, due: String? = nil, projectID: String, state: TicketState) {
        self.id = id; self.key = key; self.title = title; self.priority = priority; self.due = due
        self.projectID = projectID; self.state = state
    }

    /// Plane sends plain dates such as 2027-01-09, which sort correctly as text.
    public func isOverdue(on day: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)) -> Bool {
        guard let due else { return false }
        let d = calendar.dateComponents([.year, .month, .day], from: day)
        return due < String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    public var detail: String {
        var parts = [key, state.name]
        if priority != "none" { parts.append(priority) }
        if let due { parts.append((isOverdue() ? "was due " : "due ") + due) }
        return parts.joined(separator: ", ")
    }

    static func order(_ a: Ticket, _ b: Ticket) -> Bool {
        func rank(_ t: Ticket) -> (Int, Int, String) {
            (["started", "unstarted", "backlog"].firstIndex(of: t.state.group) ?? 3,
             ["urgent", "high", "medium", "low"].firstIndex(of: t.priority) ?? 4, t.due ?? "9999")
        }
        return rank(a) < rank(b)
    }
}

/// Talks to Plane Cloud through its v2 API.
public struct Plane {
    public typealias Send = (URLRequest) async throws -> (Data, Int)
    static let api = "https://api.plane.so/api/v2/"

    public let workspace: String
    let key: String
    let send: Send

    public init(workspace: String, key: String, send: @escaping Send = Plane.network) {
        self.workspace = Self.slug(workspace)
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.send = send
    }

    /// Accepts a workspace name or any link into the workspace.
    public static func slug(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = t.range(of: "plane.so/") else { return t }
        return t[r.upperBound...].split(separator: "/").first.map(String.init) ?? ""
    }

    public static let network: Send = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// A redirect would carry the key to wherever it points, so none is followed.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// Ephemeral, so no ticket data or key is cached on disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    public func url(_ t: Ticket) -> URL { URL(string: "https://app.plane.so/\(workspace)/browse/\(t.key)/")! }

    public func myID() async throws -> String {
        struct Me: Decodable { let id: String }
        return try await call("users/me/", as: Me.self).id
    }

    public func openTickets(assignee: String) async throws -> [Ticket] {
        try await pages(space("work-items/"), [
            "assignee_id": assignee, "state_group__in": "backlog,unstarted,started", "expand": "state",
        ]).sorted(by: Ticket.order)
    }

    public func states(project: String) async throws -> [TicketState] {
        try await pages(space("projects/\(project)/states/"), ["order_by": "sequence"]).filter { $0.group != "triage" }
    }

    public func move(_ t: Ticket, to s: TicketState) async throws {
        struct Done: Decodable { let id: String }
        let body = try JSONEncoder().encode(["state_id": s.id])
        _ = try await call(space("projects/\(t.projectID)/work-items/\(t.id)/"), method: "PATCH", body: body, as: Done.self)
    }

    private func space(_ path: String) throws -> String {
        guard !workspace.isEmpty, workspace.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            throw ShellError("That workspace name does not look right. Copy it from your Plane link.")
        }
        return "workspaces/\(workspace)/\(path)"
    }

    private struct Page<T: Decodable>: Decodable { let data: [T]; let next: Int? }

    private func pages<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> [T] {
        var all: [T] = [], offset: Int? = 0
        while let at = offset {
            let page = try await call(path, query: query.merging(["per_page": "200", "offset": "\(at)"]) { a, _ in a }, as: Page<T>.self)
            all += page.data
            offset = page.next.flatMap { $0 > at ? $0 : nil }
        }
        return all
    }

    private func call<T: Decodable>(_ path: String, query: [String: String] = [:], method: String = "GET",
                                    body: Data? = nil, as: T.Type) async throws -> T {
        var parts = URLComponents(string: Self.api + path)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var r = URLRequest(url: parts.url!)
        r.httpMethod = method
        r.httpBody = body
        r.setValue(key, forHTTPHeaderField: "X-Api-Key")
        if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, status) = try await send(r)
        guard (200..<300).contains(status) else { throw Self.problem(status, data) }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw ShellError("Plane sent an answer Perch does not understand") }
    }

    private static func problem(_ status: Int, _ data: Data) -> ShellError {
        struct Problem: Decodable { let detail: String? }
        let detail = (try? JSONDecoder().decode(Problem.self, from: data))?.detail
        switch status {
        case 401: return ShellError("Plane did not accept the API key")
        case 404: return ShellError("Plane could not find that workspace or ticket")
        case 429: return ShellError("Plane asked Perch to slow down. It will try again shortly.")
        default: return ShellError(detail ?? "Plane answered with error \(status)")
        }
    }
}
