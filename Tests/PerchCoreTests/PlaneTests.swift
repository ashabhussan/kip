import Foundation
import Testing
@testable import PerchCore

private final class Fake {
    var requests: [URLRequest] = []
    var answers: [(String, Int)]
    init(_ answers: [(String, Int)]) { self.answers = answers }
    func plane(_ workspace: String = "acme") -> Plane {
        Plane(workspace: workspace, key: " secret\n") { r in
            self.requests.append(r)
            let (text, status) = self.answers.removeFirst()
            return (Data(text.utf8), status)
        }
    }
}

private func row(_ key: String, _ group: String, _ priority: String, due: String? = nil) -> String {
    """
    {"id":"id-\(key)","identifier":"\(key)","name":"T","priority":"\(priority)","target_date":\(due.map { "\"\($0)\"" } ?? "null"),"project_id":"p1","state_id":"s","state":{"id":"s","name":"S","color":"#fff","group":"\(group)"},"labels":[]}
    """
}

@Test func ticketsFollowPagesAndSortByProgress() async throws {
    let fake = Fake([
        ("{\"data\":[\(row("A-1", "backlog", "urgent")),\(row("A-2", "started", "low"))],\"next\":200}", 200),
        ("{\"data\":[\(row("A-3", "started", "high")),\(row("A-4", "unstarted", "none"))],\"next\":null}", 200),
    ])
    let tickets = try await fake.plane().openTickets(assignee: "me")
    #expect(tickets.map(\.key) == ["A-3", "A-2", "A-4", "A-1"])
    let url = fake.requests[1].url!.absoluteString
    #expect(url.hasPrefix("https://api.plane.so/api/v2/workspaces/acme/work-items/?"))
    #expect(url.contains("assignee_id=me") && url.contains("offset=200"))
    #expect(fake.requests[0].value(forHTTPHeaderField: "X-Api-Key") == "secret")
}

@Test func moveSendsOnlyTheState() async throws {
    let fake = Fake([("{\"id\":\"t1\"}", 200)])
    let state = TicketState(id: "s2", name: "Done", group: "completed")
    let t = Ticket(id: "t1", key: "A-1", title: "T", priority: "none", projectID: "p1", state: state)
    try await fake.plane().move(t, to: state)
    let r = fake.requests[0]
    #expect(r.httpMethod == "PATCH")
    #expect(r.url!.absoluteString == "https://api.plane.so/api/v2/workspaces/acme/projects/p1/work-items/t1/")
    #expect(String(decoding: r.httpBody!, as: UTF8.self) == "{\"state_id\":\"s2\"}")
}

@Test func errorsSayWhatToDo() async throws {
    func message(_ status: Int, _ body: String = "{}") async -> String {
        do { _ = try await Fake([(body, status)]).plane().myID(); return "" } catch { return error.localizedDescription }
    }
    #expect(await message(401) == "Plane did not accept the API key")
    #expect(await message(403, "{\"code\":\"workflow_transition_denied\",\"detail\":\"Needs QA first\"}") == "Needs QA first")
    #expect(await message(500) == "Plane answered with error 500")
    #expect(await message(200, "<html>") == "Plane sent an answer Perch does not understand")
}

@Test func workspaceComesFromNameOrLink() async throws {
    #expect(Plane.slug("https://app.plane.so/acme-inc/browse/A-1/") == "acme-inc")
    #expect(Plane.slug(" acme ") == "acme")
    let fake = Fake([])
    await #expect(throws: ShellError.self) { try await fake.plane("a/../b").openTickets(assignee: "me") }
    #expect(fake.requests.isEmpty)
}

@Test func overdueStartsTheDayAfter() {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let day = ISO8601DateFormatter().date(from: "2027-01-09T12:00:00Z")!
    func late(_ due: String?) -> Bool {
        Ticket(id: "", key: "", title: "", priority: "none", due: due, projectID: "", state: .init(id: "", name: "", group: "")).isOverdue(on: day, calendar: utc)
    }
    #expect(late("2027-01-08") && !late("2027-01-09") && !late(nil))
}

/// The key must never follow a redirect to another address.
@Test func redirectsAreNotFollowed() async throws {
    let port = Int.random(in: 42_000...48_000)
    let script = "import http.server as h\nclass R(h.BaseHTTPRequestHandler):\n def do_GET(s):\n  s.send_response(302 if s.path=='/a' else 200); s.send_header('Location','/b'); s.end_headers()\n def log_message(s,*a): pass\nh.HTTPServer(('127.0.0.1',\(port)),R).serve_forever()"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-c", script]
    try p.run()
    defer { p.terminate() }
    var status = 0
    for _ in 0..<50 where status == 0 {
        try await Task.sleep(for: .milliseconds(100))
        status = (try? await Plane.network(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/a")!)).1) ?? 0
    }
    #expect(status == 302)
}

/// The real server must recognise our address and header. It costs nothing and needs no account.
@Test func realPlaneRejectsABadKey() async {
    do { _ = try await Plane(workspace: "x", key: "invalid").myID(); Issue.record("expected an error") }
    catch let e as ShellError { #expect(e.message == "Plane did not accept the API key") }
    catch { print("Skipped, no network:", error.localizedDescription) }
}
