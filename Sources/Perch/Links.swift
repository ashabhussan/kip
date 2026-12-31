import AppKit
import PerchCore
import SwiftUI

@MainActor
enum Links {
    static func app(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
    static func installed() -> [Browser] { Browser.known.filter { app($0.id) != nil } }

    static func defaultName() -> String? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return nil }
        let id = Bundle(url: app)?.bundleIdentifier
        return Browser.known.first { $0.id == id }?.name ?? app.deletingPathExtension().lastPathComponent
    }

    /// Opens the link, and returns a note when the saved choice is no longer possible.
    static func open(_ url: URL, _ choice: LinkChoice) -> String? {
        guard let id = choice.browser else { NSWorkspace.shared.open(url); return nil }
        guard let browser = Browser.known.first(where: { $0.id == id }), let app = app(id) else {
            NSWorkspace.shared.open(url)
            return "That browser is gone, so the default one opened"
        }
        let setup = NSWorkspace.OpenConfiguration()
        if let profile = choice.profile {
            // Given an unknown profile, Chromium creates a new empty one. Check first.
            if browser.profiles().contains(where: { $0.id == profile }), let args = Browser.arguments(url: url, profile: profile) {
                // The new instance hands the link to the running browser, then quits.
                setup.createsNewApplicationInstance = true
                setup.arguments = args
                NSWorkspace.shared.openApplication(at: app, configuration: setup)
                return nil
            }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
            return "That \(browser.name) profile is gone. Pick another in Settings, Links."
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
        return nil
    }
}

struct LinksForm: View {
    @ObservedObject var store: Store
    let close: () -> Void
    @State private var browsers: [Browser] = []
    @State private var profiles: [String: [BrowserProfile]] = [:]
    @State private var standard = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Links").font(.system(size: 15, weight: .semibold))
            ForEach(LinkKind.allCases) { kind in
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.title).foregroundStyle(.secondary)
                    line("Browser", browser(kind)) {
                        Text(standard.isEmpty ? "Default browser" : "Default browser (\(standard))").tag(String?.none)
                        Divider()
                        ForEach(browsers) { Text($0.name).tag(String?.some($0.id)) }
                        if let id = store.links(kind).browser, !browsers.contains(where: { $0.id == id }) { Text("Removed browser").tag(String?.some(id)) }
                    }
                    if let id = store.links(kind).browser, let list = profiles[id], !list.isEmpty {
                        line("Profile", profile(kind)) {
                            Text("Last used").tag(String?.none)
                            Divider()
                            ForEach(list) { Text($0.name).tag(String?.some($0.id)) }
                            if let id = store.links(kind).profile, !list.contains(where: { $0.id == id }) { Text("Removed profile").tag(String?.some(id)) }
                        }
                    }
                }
            }
            Text("Pick a browser to choose one of its profiles. Profiles work in Brave, Chrome, Edge and Vivaldi.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Done", action: close).panelButton(main: true) }
        }
        .padding(16)
        .onAppear {
            browsers = Links.installed()
            profiles = Dictionary(uniqueKeysWithValues: browsers.map { ($0.id, $0.profiles()) })
            standard = Links.defaultName() ?? ""
        }
    }

    private func line<Options: View>(_ label: String, _ choice: Binding<String?>, @ViewBuilder _ options: () -> Options) -> some View {
        HStack {
            Text(label).frame(width: 56, alignment: .leading)
            Picker(label, selection: choice, content: options).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func browser(_ kind: LinkKind) -> Binding<String?> {
        Binding(get: { store.links(kind).browser }, set: { store.setLinks(kind, LinkChoice(browser: $0)) })
    }

    private func profile(_ kind: LinkKind) -> Binding<String?> {
        Binding(get: { store.links(kind).profile }, set: { store.setLinks(kind, LinkChoice(browser: store.links(kind).browser, profile: $0)) })
    }
}
