import Foundation
import Testing
@testable import PerchCore

@Test func ignoringIsRememberedAndReversible() throws {
    var list = IgnoreList()
    list.add("pr:1", title: "One")
    list.add("pr:1", title: "One again")
    list.add("ticket:1", title: "Two")
    let loaded = try JSONDecoder().decode(IgnoreList.self, from: JSONEncoder().encode(list))
    #expect(loaded == list)
    #expect(loaded.items.map(\.title) == ["One", "Two"])
    list.remove("pr:1")
    #expect(!list.contains("pr:1") && list.contains("ticket:1"))
}

@Test func ignoredServersStayIgnoredAfterARestart() {
    func box(_ id: String) -> Server { Server(id: "docker-\(id)", name: "pg", ports: [], kind: .container(id: id)) }
    func app(_ pid: Int32) -> Server { Server(id: "pid-\(pid)", name: "web", ports: [3000], folder: "/a/web", kind: .process(pid: pid)) }
    #expect(box("a").ignoreID == box("b").ignoreID)
    #expect(app(1).ignoreID == app(2).ignoreID)
    #expect(box("a").ignoreID != app(1).ignoreID)
    func db(_ port: Int) -> Server { Server(id: "\(port)", name: "postgres", ports: [port], kind: .process(pid: 1)) }
    #expect(db(5432).ignoreID != db(5433).ignoreID)
}
