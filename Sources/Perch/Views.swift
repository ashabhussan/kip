import AppKit
import PerchCore
import SwiftUI

extension Color {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func c(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) })
    }
    static let panel = pair(0xFFFFFF, 0x1D2628), fill = pair(0xEEF3F3, 0x2B373A), rule = pair(0xE3E9E9, 0x344043)
    static let ink = pair(0x142225, 0xEEF4F4), mute = pair(0x58686B, 0xA3B3B5), act = pair(0x0B5A6B, 0x8BD3DF)
    static let onAct = pair(0xFFFFFF, 0x0C2429), bad = pair(0xB23422, 0xFF9D8C)
}

struct Pill: ButtonStyle {
    var main = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 11).frame(height: 28)
            .foregroundStyle(main ? Color.onAct : .act)
            .background(main ? Color.act : .fill, in: .rect(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The system switch turns grey when its window is not focused, which makes on look like off.
struct Switch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? Color.pair(0x0B5A6B, 0x3B9AAB) : .pair(0x839295, 0x5B6B6E))
                .frame(width: 40, height: 24)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).padding(3) }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct Panel: View {
    @ObservedObject var store: Store
    var scrolls = true
    @State var query = ""
    @State var confirming: String?
    @State private var editing: SavedServer?
    @State var connecting = false
    @State private var showAll = false
    private let shortList = 6

    private func match(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    var body: some View {
        VStack(spacing: 0) {
            if connecting {
                PlaneForm(store: store) { connecting = false }
            } else if let editing {
                ServerForm(server: editing, isSaved: store.saved.contains { $0.id == editing.id },
                           save: { store.save($0); self.editing = nil },
                           forget: { store.forget($0); self.editing = nil },
                           cancel: { self.editing = nil })
            } else {
                TextField("Filter PRs, tickets and servers", text: $query).textFieldStyle(.plain).font(.system(size: 14))
                    .padding(.horizontal, 12).frame(height: 36).background(Color.fill, in: .rect(cornerRadius: 8)).padding(12)
                if scrolls { ScrollView { lists }.frame(height: 540) } else { lists }
                footer
            }
        }
        .frame(width: 400).background(Color.panel).foregroundStyle(Color.ink)
        .task { if scrolls { await store.watch() } }
        .onDisappear { confirming = nil }
        // An armed button goes back to normal, so a later stray click cannot confirm it.
        .task(id: confirming) {
            guard confirming != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            confirming = nil
        }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            let prs = store.prs.filter { match($0.title + " " + $0.detail) }
            heading("Pull requests waiting on you") { EmptyView() }
            if let e = store.prError { note("GitHub did not answer: \(e)", bad: true) }
            else if prs.isEmpty { note(!store.loadedPRs ? "Checking GitHub" : query.isEmpty ? "Nothing is waiting on you." : "No matches.") }
            ForEach(prs) { prRow($0) }

            ticketList

            let servers = store.servers.filter { match($0.name + " " + $0.detail) }
            heading("Dev servers") {
                if store.servers.contains(where: \.isOn) {
                    Button(confirming == "all" ? "Stop all, including Docker?" : "Stop all") {
                        if confirming == "all" { confirming = nil; Task { await store.stopAll() } } else { confirming = "all" }
                    }.buttonStyle(.plain).foregroundStyle(confirming == "all" ? Color.bad : .act)
                }
            }
            if let e = store.serverError { note(e, bad: true) }
            else if servers.isEmpty { note(!store.loadedServers ? "Looking for servers" : query.isEmpty ? "Nothing is running. Add a server to start it from here." : "No matches.") }
            ForEach(servers) { serverRow($0) }
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    @ViewBuilder private var ticketList: some View {
        let found = store.tickets.filter { match($0.title + " " + $0.detail) }
        let short = !showAll && query.isEmpty && found.count > shortList
        heading("Your Plane tickets") {
            if store.plane == nil {
                Button("Connect") { connecting = true }.buttonStyle(.plain).foregroundStyle(Color.act)
            } else if found.count > shortList && query.isEmpty {
                Button(showAll ? "Show fewer" : "Show all \(found.count)") { showAll.toggle() }.buttonStyle(.plain).foregroundStyle(Color.act)
            }
        }
        .contextMenu { if store.plane != nil { Button("Plane settings") { connecting = true } } }
        if store.plane == nil { note("Connect Plane to see the tickets assigned to you.") }
        else {
            if let e = store.ticketError {
                note(e, bad: true)
                Button("Plane settings") { connecting = true }.buttonStyle(Pill()).padding(.bottom, 8)
            } else if found.isEmpty { note(!store.loadedTickets ? "Checking Plane" : query.isEmpty ? "No open tickets." : "No matches.") }
            ForEach(short ? Array(found.prefix(shortList)) : found) { ticketRow($0) }
        }
    }

    private func ticketRow(_ t: Ticket) -> some View {
        row(t.title, t.detail, bad: t.isOverdue()) {
            if store.busy.contains(t.id) { ProgressView().controlSize(.small) }
            else {
                if let states = store.states[t.projectID] {
                    Menu("Move") {
                        ForEach(states.filter { $0.id != t.state.id }) { s in
                            Button(s.name) { Task { await store.move(t, to: s) } }
                        }
                    }
                    .menuStyle(.button).buttonStyle(Pill()).menuIndicator(.hidden).fixedSize()
                }
                if let plane = store.plane { Button("Open") { NSWorkspace.shared.open(plane.url(t)) }.buttonStyle(Pill()) }
            }
        }
    }

    private func heading<V: View>(_ text: String, @ViewBuilder _ side: () -> V) -> some View {
        HStack { Text(text).foregroundStyle(Color.mute); Spacer(); side() }
            .font(.system(size: 12, weight: .semibold)).padding(.top, 12).padding(.bottom, 6)
    }

    private func note(_ text: String, bad: Bool = false) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(bad ? Color.bad : .mute).lineLimit(4).padding(.vertical, 8)
    }

    private func row<V: View>(_ title: String, _ detail: String, bad: Bool, @ViewBuilder _ side: () -> V) -> some View {
        VStack(spacing: 0) {
            Color.rule.frame(height: 1)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 12)).foregroundStyle(bad ? Color.bad : .mute).lineLimit(1)
                }
                Spacer(minLength: 0)
                side()
            }.padding(.vertical, 8)
        }.help(title)
    }

    private func prRow(_ pr: PullRequest) -> some View {
        row(pr.title, pr.detail, bad: pr.isBad) {
            if store.busy.contains(pr.id) { ProgressView().controlSize(.small) }
            else {
                if pr.reason == .reviewRequested && pr.checks != .failed {
                    Button(confirming == pr.id ? "Confirm approval" : "Approve") {
                        if confirming == pr.id { confirming = nil; Task { await store.approve(pr) } } else { confirming = pr.id }
                    }.buttonStyle(Pill(main: confirming == pr.id))
                }
                Button("Open") { NSWorkspace.shared.open(pr.url) }.buttonStyle(Pill())
            }
        }
    }

    private func serverRow(_ s: Server) -> some View {
        row(s.name, s.detail, bad: s.crashing) {
            if store.busy.contains(s.id) { ProgressView().controlSize(.small) }
            else {
                if s.isOn, s.saved == nil, s.folder != nil {
                    Button("Save") { editing = draft(s) }.buttonStyle(Pill()).help("Save this server so Perch can start it later")
                }
                if s.isOn, case .process = s.kind, let port = s.ports.first {
                    Button("Open") { NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!) }.buttonStyle(Pill())
                }
                Toggle(s.name, isOn: Binding(get: { s.isOn }, set: { _ in Task { await store.toggle(s) } }))
                    .toggleStyle(Switch())
            }
        }
        .contextMenu {
            if let saved = s.saved {
                Button("Edit") { editing = saved }
                Button("Show log") { NSWorkspace.shared.open(Servers.logFile(saved)) }
            }
        }
    }

    private func draft(_ s: Server) -> SavedServer {
        SavedServer(name: s.name, folder: s.folder ?? "", command: s.folder.map(Servers.guessCommand) ?? "", port: s.ports.first ?? 3000)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Text(store.message ?? "\(store.servers.filter { $0.isOn && !$0.crashing }.count) running").lineLimit(2)
            Spacer()
            Button("Add server") { editing = SavedServer(name: "", folder: "~/", command: "", port: 3000) }
            Menu("Settings") {
                Toggle("Open at login", isOn: Binding(get: { store.opensAtLogin }, set: { store.setOpensAtLogin($0) }))
                Button("Plane") { connecting = true }
                Divider()
                Button("Quit Perch") { NSApp.terminate(nil) }
            }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).padding(.horizontal, 16).frame(minHeight: 42).background(Color.fill)
    }
}

struct PlaneForm: View {
    @ObservedObject var store: Store
    let close: () -> Void
    @State private var workspace = ""
    @State private var key = ""
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.plane == nil ? "Connect Plane" : "Plane settings").font(.system(size: 15, weight: .semibold))
            if let plane = store.plane { Text("Connected to \(plane.workspace).").font(.system(size: 13)) }
            Text("In Plane, open Profile settings, then Personal Access Tokens, and add a token. It can do anything you can do in Plane. Perch keeps it in your Mac's keychain.")
                .font(.system(size: 13)).foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true)
            label("Workspace name or link")
            TextField("app.plane.so/your-workspace", text: $workspace).textFieldStyle(.roundedBorder)
            label("API token")
            SecureField("Paste the token", text: $key).textFieldStyle(.roundedBorder)
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(Color.bad).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if store.plane != nil { Button("Disconnect") { store.disconnectPlane(); close() }.buttonStyle(Pill()) }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button("Cancel", action: close).buttonStyle(Pill())
                Button("Connect", action: connect).buttonStyle(Pill(main: true)).disabled(!ready).opacity(ready ? 1 : 0.5)
            }
        }
        .padding(16)
        .onAppear { workspace = store.plane?.workspace ?? "" }
    }

    private var ready: Bool { !workspace.isEmpty && !key.isEmpty && !checking }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Color.mute).padding(.bottom, -8)
    }

    private func connect() {
        checking = true
        error = nil
        Task {
            do { try await store.connect(workspace: workspace, key: key); key = ""; close() }
            catch { self.error = error.localizedDescription }
            checking = false
        }
    }
}

struct ServerForm: View {
    @State var server: SavedServer
    let isSaved: Bool
    let save: (SavedServer) -> Void, forget: (SavedServer) -> Void, cancel: () -> Void

    private var ready: Bool {
        !server.name.isEmpty && !server.folder.isEmpty && !server.command.isEmpty && (1...65535).contains(server.port)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isSaved ? "Edit server" : "Add server").font(.system(size: 15, weight: .semibold))
            field("Name", $server.name, "Web app")
            field("Folder", $server.folder, "~/code/web")
            field("Start command", $server.command, "pnpm dev")
            VStack(alignment: .leading, spacing: 4) {
                Text("Port").font(.system(size: 12)).foregroundStyle(Color.mute)
                TextField("3000", value: $server.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
            }
            HStack {
                if isSaved { Button("Forget") { forget(server) }.buttonStyle(Pill()) }
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(Pill())
                Button("Save") { save(server) }.buttonStyle(Pill(main: true)).disabled(!ready).opacity(ready ? 1 : 0.5)
            }
        }.padding(16)
    }

    private func field(_ label: String, _ text: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(Color.mute)
            TextField(hint, text: text).textFieldStyle(.roundedBorder)
        }
    }
}
