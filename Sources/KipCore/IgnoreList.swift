import Foundation

/// Things you chose to hide. They stay hidden until you bring them back.
public struct IgnoreList: Codable, Equatable {
    public struct Item: Codable, Equatable, Identifiable {
        public let id: String
        public let title: String
    }

    public private(set) var items: [Item] = []
    public init() {}

    public func contains(_ id: String) -> Bool { items.contains { $0.id == id } }

    public mutating func add(_ id: String, title: String) {
        if !contains(id) { items.append(Item(id: id, title: title)) }
    }

    public mutating func remove(_ id: String) { items.removeAll { $0.id == id } }
}

extension PullRequest {
    public var ignoreID: String { "pr:\(id)" }
}

extension Ticket {
    public var ignoreID: String { "ticket:\(id)" }
}

extension Server {
    /// Process and container ids change on every restart, so an unsaved server is remembered by its name.
    public var ignoreID: String {
        if let saved { return "server:\(saved.id.uuidString)" }
        if case .container = kind { return "docker:\(name)" }
        // Two databases share a name, so their port tells them apart.
        return "server:\(folder ?? "\(name):\(ports.first ?? 0)")"
    }
}
