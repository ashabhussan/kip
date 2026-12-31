import AppKit
import PerchCore
import SwiftUI

extension View {
    /// The standard button. The panel itself is glass, and glass on glass is hard to read.
    @ViewBuilder func panelButton(main: Bool = false) -> some View {
        if main { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }
}

/// One line of the panel. Clicking it opens the item. Its actions show while the pointer is on it.
struct Row<Actions: View, Fixed: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    var bad = false
    var busy = false
    var pinned = false
    var open: (() -> Void)?
    let ignore: () -> Void
    @ViewBuilder let actions: Actions
    @ViewBuilder let fixed: Fixed
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Button { open?() } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon).foregroundStyle(tint).font(.system(size: 14)).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).lineLimit(1)
                        Text(detail).font(.subheadline).foregroundStyle(bad ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if busy { ProgressView().controlSize(.small) }
            else {
                if hovering || pinned {
                    HStack(spacing: 6) {
                        actions
                        Button("Ignore", systemImage: "eye.slash", action: ignore).labelStyle(.iconOnly).help("Ignore")
                    }
                    .panelButton().controlSize(.small)
                }
                fixed
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.primary.opacity(hovering ? 0.1 : 0), in: .rect(cornerRadius: 8))
        .onHover { hovering = $0 }
        .help(title)
        .contextMenu {
            if let open { Button("Open", action: open) }
            Button("Ignore", action: ignore)
        }
        .accessibilityAction(named: "Ignore", ignore)
    }
}

struct Panel: View {
    @ObservedObject var store: Store
    var scrolls = true
    @State var query = ""
    @State var confirming: String?
    @State private var editing: SavedServer?
    @State var connecting = false
    @State var linking = false
    @State private var showAll = false
    @State private var height: CGFloat = 300
    private let shortList = 6

    private func match(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    var body: some View {
        VStack(spacing: 0) {
            if connecting {
                PlaneForm(store: store) { connecting = false }
            } else if linking {
                LinksForm(store: store) { linking = false }
            } else if let editing {
                ServerForm(server: editing, isSaved: store.saved.contains { $0.id == editing.id },
                           save: { store.save($0); self.editing = nil },
                           forget: { store.forget($0); self.editing = nil },
                           cancel: { self.editing = nil })
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $query).textFieldStyle(.plain)
                }
                .padding(.horizontal, 10).frame(height: 30).background(.primary.opacity(0.08), in: .capsule).padding(10)
                if scrolls {
                    ScrollView {
                        lists.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    }
                    .frame(height: min(height, 560)).scrollBounceBehavior(.basedOnSize)
                } else { lists }
                Divider().padding(.horizontal, 14)
                footer
            }
        }
        .frame(width: 380)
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
            prList
            Divider().padding(.horizontal, 8).padding(.top, 6)
            ticketList
            Divider().padding(.horizontal, 8).padding(.top, 6)
            serverList
        }
        .padding(.horizontal, 6).padding(.bottom, 8)
    }

    private func heading<V: View>(_ text: String, @ViewBuilder _ side: () -> V) -> some View {
        HStack { Text(text).fontWeight(.semibold); Spacer(); side().buttonStyle(.plain) }
            .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 9).padding(.bottom, 3)
    }

    private func note(_ text: String, bad: Bool = false) -> some View {
        Text(text).foregroundStyle(bad ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(4)
            .padding(.horizontal, 8).padding(.vertical, 5)
    }

    @ViewBuilder private var prList: some View {
        let prs = store.shownPRs.filter { match($0.title + " " + $0.detail) }
        heading("Pull requests waiting on you") { EmptyView() }
        if let e = store.prError { note("GitHub did not answer: \(e)", bad: true) }
        else if prs.isEmpty { note(!store.loadedPRs ? "Checking GitHub" : query.isEmpty ? "Nothing is waiting on you." : "No matches.") }
        ForEach(prs) { pr in
            let look: (String, Color) = pr.reason == .changesRequested ? ("exclamationmark.bubble.fill", .orange)
                : pr.checks == .failed ? ("xmark.circle.fill", .red)
                : pr.checks == .passed ? ("checkmark.circle.fill", .green)
                : pr.checks == .running ? ("clock.fill", .yellow) : ("circle.dashed", .secondary)
            Row(icon: look.0, tint: look.1, title: pr.title, detail: pr.detail, bad: pr.isBad,
                busy: store.busy.contains(pr.id), pinned: confirming == pr.id,
                open: { store.open(pr.url, .github) },
                ignore: { store.ignore(pr.ignoreID, title: "\(pr.repo) #\(pr.number) \(pr.title)") }) {
                if pr.reason == .reviewRequested && pr.checks != .failed {
                    Button(confirming == pr.id ? "Confirm approval" : "Approve") {
                        if confirming == pr.id { confirming = nil; Task { await store.approve(pr) } } else { confirming = pr.id }
                    }
                }
            } fixed: { EmptyView() }
        }
    }

    @ViewBuilder private var ticketList: some View {
        let found = store.shownTickets.filter { match($0.title + " " + $0.detail) }
        let short = !showAll && query.isEmpty && found.count > shortList
        heading("Your Plane tickets") {
            if store.plane == nil { Button("Connect") { connecting = true } }
            else if found.count > shortList && query.isEmpty {
                Button(showAll ? "Show fewer" : "Show all \(found.count)") { showAll.toggle() }
            }
        }
        if store.plane == nil { note("Connect Plane to see the tickets assigned to you.") }
        else {
            if let e = store.ticketError {
                note(e, bad: true)
                Button("Plane settings") { connecting = true }.panelButton().padding(.horizontal, 8).padding(.bottom, 6)
            } else if found.isEmpty { note(!store.loadedTickets ? "Checking Plane" : query.isEmpty ? "No open tickets." : "No matches.") }
            ForEach(short ? Array(found.prefix(shortList)) : found) { t in
                Row(icon: t.state.group == "started" ? "circle.lefthalf.filled" : t.state.group == "unstarted" ? "circle" : "circle.dashed",
                    tint: t.state.group == "started" ? .orange : .secondary, title: t.title, detail: t.detail, bad: t.isOverdue(),
                    busy: store.busy.contains(t.id),
                    open: { if let plane = store.plane { store.open(plane.url(t), .plane) } },
                    ignore: { store.ignore(t.ignoreID, title: "\(t.key) \(t.title)") }) {
                    if let states = store.states[t.projectID] {
                        Menu("Move") {
                            ForEach(states.filter { $0.id != t.state.id }) { s in Button(s.name) { Task { await store.move(t, to: s) } } }
                        }
                        .menuStyle(.button).fixedSize()
                    }
                } fixed: { EmptyView() }
            }
        }
    }

    @ViewBuilder private var serverList: some View {
        let servers = store.shownServers.filter { match($0.name + " " + $0.detail) }
        heading("Dev servers") {
            if store.shownServers.contains(where: \.isOn) {
                Button(confirming == "all" ? "Stop all, including Docker?" : "Stop all") {
                    if confirming == "all" { confirming = nil; Task { await store.stopAll() } } else { confirming = "all" }
                }.foregroundStyle(confirming == "all" ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        }
        if let e = store.serverError { note(e, bad: true) }
        else if servers.isEmpty { note(!store.loadedServers ? "Looking for servers" : query.isEmpty ? "Nothing is running." : "No matches.") }
        ForEach(servers) { s in
            Row(icon: s.crashing ? "exclamationmark.triangle.fill" : s.isContainer ? "shippingbox.fill" : "terminal.fill",
                tint: s.crashing ? .red : s.isOn ? .green : .secondary, title: s.name, detail: s.detail, bad: s.crashing,
                busy: store.busy.contains(s.id), open: site(s).map { url in { NSWorkspace.shared.open(url) } },
                ignore: { store.ignore(s.ignoreID, title: s.name) }) {
                if s.isOn, s.saved == nil, s.folder != nil {
                    Button("Save") { editing = draft(s) }.help("Save this server so Perch can start it later")
                }
                if let saved = s.saved {
                    Button("Log", systemImage: "doc.text") { NSWorkspace.shared.open(Servers.logFile(saved)) }.labelStyle(.iconOnly).help("Show log")
                    Button("Edit", systemImage: "pencil") { editing = saved }.labelStyle(.iconOnly).help("Edit")
                }
            } fixed: {
                Toggle(s.name, isOn: Binding(get: { s.isOn }, set: { _ in Task { await store.toggle(s) } }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.green)
            }
        }
    }

    private func site(_ s: Server) -> URL? {
        guard case .process = s.kind, let port = s.ports.first else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    private func draft(_ s: Server) -> SavedServer {
        SavedServer(name: s.name, folder: s.folder ?? "", command: s.folder.map(Servers.guessCommand) ?? "", port: s.ports.first ?? 3000)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(store.message ?? "\(store.shownServers.filter { $0.isOn && !$0.crashing }.count) running").foregroundStyle(.secondary).lineLimit(2)
            if let id = store.undoID { Button("Undo") { store.unignore(id) }.buttonStyle(.plain).fontWeight(.medium) }
            Spacer()
            Button("Add server", systemImage: "plus") { editing = SavedServer(name: "", folder: "~/", command: "", port: 3000) }
                .labelStyle(.iconOnly).buttonStyle(.plain).help("Add server")
            Menu("Settings", systemImage: "gearshape") {
                if !store.ignored.items.isEmpty {
                    Menu("Ignored (\(store.ignored.items.count))") {
                        Section("Choose one to bring it back") {
                            ForEach(store.ignored.items) { item in Button(item.title) { store.unignore(item.id) } }
                        }
                    }
                }
                Button("Plane") { connecting = true }
                Button("Links") { linking = true }
                Toggle("Open at login", isOn: Binding(get: { store.opensAtLogin }, set: { store.setOpensAtLogin($0) }))
                Divider()
                Button("Quit Perch") { NSApp.terminate(nil) }
            }
            .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Settings")
        }
        .padding(.horizontal, 14).frame(minHeight: 38)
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
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            label("Workspace name or link")
            TextField("app.plane.so/your-workspace", text: $workspace).textFieldStyle(.roundedBorder)
            label("API token")
            SecureField("Paste the token", text: $key).textFieldStyle(.roundedBorder)
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if store.plane != nil { Button("Disconnect") { store.disconnectPlane(); close() }.panelButton() }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button("Cancel", action: close).panelButton()
                Button("Connect", action: connect).panelButton(main: true).disabled(!ready)
            }
        }
        .padding(16)
        .onAppear { workspace = store.plane?.workspace ?? "" }
    }

    private var ready: Bool { !workspace.isEmpty && !key.isEmpty && !checking }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, -8)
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
                Text("Port").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("3000", value: $server.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
            }
            HStack {
                if isSaved { Button("Forget") { forget(server) }.panelButton() }
                Spacer()
                Button("Cancel", action: cancel).panelButton()
                Button("Save") { save(server) }.panelButton(main: true).disabled(!ready)
            }
        }.padding(16)
    }

    private func field(_ label: String, _ text: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            TextField(hint, text: text).textFieldStyle(.roundedBorder)
        }
    }
}
