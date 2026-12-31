import AppKit
import KipCore
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
            func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil } }
            Snapshot.write(to: args[i + 1], dark: args.contains("--dark"), query: value("--query") ?? "",
                           confirming: value("--confirming"), after: value("--after").flatMap(Double.init) ?? 0.3)
        } else if let i = args.firstIndex(of: "--icon"), args.count > i + 1 {
            do { try Logo.writeIcon(to: args[i + 1]) } catch { print(error.localizedDescription); exit(1) }
        } else if args.contains("--status") {
            Task { await status(); exit(0) }
            dispatchMain()
        } else { KipApp.main() }
    }

    /// Prints what the panel would show.
    static func status() async {
        do { for p in try await GitHub.fetch().prs { print("PR      ", p.title, "|", p.detail) } }
        catch { print("GitHub failed:", error.localizedDescription) }
        do { for s in try await Servers.processes() + (Servers.containers() ?? []) { print("Server  ", s.name, "|", s.detail) } }
        catch { print("Servers failed:", error.localizedDescription) }
    }
}

enum Kip {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
    static let releases = URL(string: "https://github.com/ashabhussan/kip/releases")!
}

struct KipApp: App {
    @StateObject private var store = CommandLine.arguments.contains("--demo") ? Store.sample() : Store(older: Store.Older())
    var body: some Scene {
        MenuBarExtra {
            Panel(store: store)
        } label: {
            Image(nsImage: Logo.menuBar)
            if store.showsNumber, !store.shownPRs.isEmpty { Text("\(store.shownPRs.count)") }
        }
        .menuBarExtraStyle(.window)
    }
}

extension Store {
    /// Made-up data for --demo and --snapshot. Its buttons save and stop nothing. Clicking a row still opens a link.
    static func sample() -> Store {
        let store = Store(live: false)
        let url = URL(string: "https://github.com")!
        store.prs = [
            PullRequest(id: "1", number: 482, title: "Fix image upload on Safari when the photo is larger than ten megabytes", repo: "web", author: "sam", url: url, headSHA: "4f1c2ab9", checks: .passed, reason: .reviewRequested),
            PullRequest(id: "2", number: 479, title: "Add yearly billing toggle", repo: "web", author: "me", url: url, headSHA: "", checks: .failed, reason: .checksFailed),
        ]
        store.servers = [
            Server(id: "1", name: "Web app", ports: [3000], memoryMB: 640, kind: .process(pid: 1), webPort: 3000),
            Server(id: "2", name: "API", ports: [4000], kind: .stopped),
            Server(id: "3", name: "mongo-setup", ports: [], kind: .container(id: "x"), crashing: true),
        ]
        if !CommandLine.arguments.contains("--no-plane") {
            store.plane = Plane(workspace: "sample", key: "")
            let doing = TicketState(id: "a", name: "In progress", group: "started"), todo = TicketState(id: "b", name: "Todo", group: "unstarted")
            store.tickets = [
                Ticket(id: "t1", key: "WEB-214", title: "Published page shows old favicon", priority: "high", projectID: "p", state: doing),
                Ticket(id: "t2", key: "WEB-198", title: "Let users duplicate a section", priority: "none", due: "2026-01-09", projectID: "p", state: todo),
            ]
            store.states = ["p": [todo, doing]]
            store.loadedTickets = true
        }
        store.loadedPRs = true; store.loadedServers = true
        if CommandLine.arguments.contains("--links") {
            store.setLinks(.plane, LinkChoice(browser: Browser.known[0].id))
        }
        return store
    }
}

/// Draws the panel with sample data into a PNG, to check the design without opening the app.
@MainActor
enum Snapshot {
    static func write(to path: String, dark: Bool, query: String, confirming: String?, after: Double) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let store = Store.sample()
        let host = NSHostingView(rootView: Panel(store: store, scrolls: false, query: query, confirming: confirming, connecting: CommandLine.arguments.contains("--connect"), linking: CommandLine.arguments.contains("--links"))
            .background(dark ? Color(white: 0.13) : .white))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + after)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
        host.cacheDisplay(in: host.bounds, to: rep)
        do { try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) } catch { print(error); exit(1) }
    }
}
