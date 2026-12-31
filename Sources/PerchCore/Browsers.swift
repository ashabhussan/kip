import Foundation

public struct BrowserProfile: Identifiable, Equatable {
    public let id: String  // The folder name, such as "Profile 1". This is what the browser takes.
    public let name: String
}

/// Where one kind of link opens. No browser means the Mac's default one.
public struct LinkChoice: Codable, Equatable {
    public var browser: String?
    public var profile: String?
    public init(browser: String? = nil, profile: String? = nil) { self.browser = browser; self.profile = profile }
}

public enum LinkKind: String, CaseIterable, Identifiable {
    case github, plane
    public var id: String { rawValue }
    public var title: String { self == .github ? "GitHub links" : "Plane links" }
}

public struct Browser: Identifiable, Equatable {
    public let id: String  // Bundle identifier.
    public let name: String
    /// Folder in Application Support that lists its profiles. Only Chromium browsers can open a link in a chosen one.
    let data: String?

    /// A fixed list, because macOS also reports test browsers and terminals as able to open links.
    public static let known = [
        Browser(id: "com.brave.Browser", name: "Brave", data: "BraveSoftware/Brave-Browser"),
        Browser(id: "com.google.Chrome", name: "Chrome", data: "Google/Chrome"),
        Browser(id: "com.microsoft.edgemac", name: "Edge", data: "Microsoft Edge"),
        Browser(id: "com.vivaldi.Vivaldi", name: "Vivaldi", data: "Vivaldi"),
        Browser(id: "com.apple.Safari", name: "Safari", data: nil),
        Browser(id: "org.mozilla.firefox", name: "Firefox", data: nil),
        Browser(id: "company.thebrowser.Browser", name: "Arc", data: nil),
        Browser(id: "app.zen-browser.zen", name: "Zen", data: nil),
        Browser(id: "com.operasoftware.Opera", name: "Opera", data: nil),
    ]

    public func profiles(support: URL = .applicationSupportDirectory) -> [BrowserProfile] {
        guard let data, let file = try? Data(contentsOf: support.appending(path: "\(data)/Local State")) else { return [] }
        return Self.parseProfiles(file)
    }

    static func parseProfiles(_ data: Data) -> [BrowserProfile] {
        struct State: Decodable {
            struct Profiles: Decodable { let info_cache: [String: Info] }
            struct Info: Decodable { let name: String? }
            let profile: Profiles
        }
        guard let found = try? JSONDecoder().decode(State.self, from: data) else { return [] }
        return found.profile.info_cache.map { BrowserProfile(id: $0.key, name: $0.value.name ?? $0.key) }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// Only web addresses, so nothing from a server can be read as a browser option.
    public static func arguments(url: URL, profile: String) -> [String]? {
        guard ["https", "http"].contains(url.scheme?.lowercased()) else { return nil }
        return ["--profile-directory=\(profile)", url.absoluteString]
    }
}
