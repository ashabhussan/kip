import AppKit
import KipCore
import SwiftUI

extension View {
    /// The standard button. The panel itself is glass, and glass on glass is hard to read.
    @ViewBuilder func panelButton(main: Bool = false) -> some View {
        if main { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }

    /// Lets Tab reach a button and Space or Return press it, whatever the keyboard navigation setting in macOS is.
    /// Holding the key does nothing more, so it cannot run through a confirmation.
    func keyboardPress(_ run: @escaping () -> Void) -> some View {
        focusable().onKeyPress(keys: [.space, .return], phases: .down) { _ in run(); return .handled }
    }
}

/// One line of the panel. Clicking it opens the item. Its actions show while the pointer or the keyboard is on it,
/// and are in its context menu and VoiceOver actions too.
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
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            if let open { Button(action: open) { text }.buttonStyle(.plain).keyboardPress(open) }
            else { text.focusable().accessibilityElement(children: .combine) }
            if busy { ProgressView().controlSize(.small) }
            else {
                if hovering || focused || pinned {
                    HStack(spacing: 6) {
                        actions
                        Button("Ignore", systemImage: "eye.slash", action: ignore).labelStyle(.iconOnly).help("Ignore").keyboardPress(ignore)
                    }
                    .panelButton().controlSize(.small)
                }
                fixed
            }
        }
        .focused($focused)  // The whole row, so its buttons stay while you tab through them.
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.primary.opacity(hovering ? 0.1 : 0), in: .rect(cornerRadius: 8))
        .onHover { hovering = $0 }
        .help(title)
        .contextMenu {
            if let open { Button("Open", action: open) }
            if !busy { actions }
            Button("Ignore", action: ignore)
        }
        .accessibilityActions {
            if !busy { actions }
            Button("Ignore", action: ignore)
        }
    }

    private var text: some View {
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
}

struct Panel: View {
    @ObservedObject var store: Store
    var scrolls = true
    @State var query = ""
    @State var confirming: String?
    @State private var armedAt = Date.distantPast
    @State private var armedServers: Set<String> = []
    @State private var editing: SavedServer?
    @State var connecting = false
    @State var linking = false
    @State private var showAll = false
    @State private var height: CGFloat = 300
    private let shortList = 6

    private func match(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    /// The first click arms a button and the second one runs it. A double-click only arms it.
    private func confirm(_ id: String, _ run: () -> Void) {
        if confirming != id { confirming = id; armedAt = .now }
        else if Date.now.timeIntervalSince(armedAt) > 0.6 { confirming = nil; run() }
    }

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
        if let e = store.prError { note(e, bad: true) }
        if prs.isEmpty, store.prError == nil { note(!store.loadedPRs ? "Checking GitHub" : query.isEmpty ? "Nothing is waiting on you." : "No matches.") }
        ForEach(prs) { pr in
            let changed = store.changedSinceOpened(pr)
            let armed = "\(pr.id)\(pr.headSHA)"  // New commits change this, which disarms the button.
            let look: (String, Color) = pr.reason == .changesRequested ? ("exclamationmark.bubble.fill", .orange)
                : pr.reason == .hasConflicts ? ("exclamationmark.triangle.fill", .orange)
                : pr.checks == .failed ? ("xmark.circle.fill", .red)
                : pr.checks == .passed ? ("checkmark.circle.fill", .green)
                : pr.checks == .running ? ("clock.fill", .yellow) : ("circle.dashed", .secondary)
            Row(icon: look.0, tint: look.1, title: pr.title, detail: changed ? "New commits since you opened it, \(pr.repo) #\(pr.number)" : pr.detail, bad: pr.isBad || changed,
                busy: store.busy.contains(pr.id), pinned: confirming == armed,
                open: { store.openPR(pr) },
                ignore: { store.ignore(pr.ignoreID, title: "\(pr.repo) #\(pr.number) \(pr.title)") }) {
                if pr.reason == .reviewRequested && pr.checks != .failed && !changed {
                    let approve = { confirm(armed) { Task { await store.approve(pr) } } }
                    Button(confirming == armed ? "Approve \(pr.headSHA.prefix(7))?" : "Approve", action: approve).keyboardPress(approve)
                }
            } fixed: { EmptyView() }
        }
    }

    @ViewBuilder private var ticketList: some View {
        let found = store.shownTickets.filter { match($0.title + " " + $0.detail) }
        let short = !showAll && query.isEmpty && found.count > shortList
        heading("Your Plane tickets") {
            if store.planeKey == .waiting { EmptyView() }
            else if store.planeKey == .unreadable { Button("Try again") { Task { await store.loadPlane() } } }
            else if store.plane == nil { Button("Connect") { connecting = true } }
            else if found.count > shortList && query.isEmpty {
                Button(showAll ? "Show fewer" : "Show all \(found.count)") { showAll.toggle() }
            }
        }
        if store.planeKey == .waiting { note("Waiting for macOS to let Kip read your Plane token.") }
        else if store.planeKey == .unreadable { note("Kip could not read your saved Plane token.", bad: true) }
        else if store.plane == nil { note("Connect Plane to see the tickets assigned to you.") }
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
            let on = servers.filter(\.isOn)  // Only what is on screen: not ignored, and matching the search.
            if !on.isEmpty {
                Button(confirming == "all" ? "Stop \(on.count), including Docker?" : query.isEmpty ? "Stop all" : "Stop these") {
                    if confirming != "all" { armedServers = Set(on.map(\.id)) }
                    confirm("all") { Task { await store.stop(on.filter { armedServers.contains($0.id) }) } }
                }.foregroundStyle(confirming == "all" ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        }
        if let e = store.serverError { note(e, bad: true) }
        if servers.isEmpty, store.serverError == nil { note(!store.loadedServers ? "Looking for servers" : query.isEmpty ? "Nothing is running." : "No matches.") }
        ForEach(servers) { s in
            Row(icon: s.crashing ? "exclamationmark.triangle.fill" : s.isContainer ? "shippingbox.fill" : "terminal.fill",
                tint: s.crashing ? .red : s.isOn ? .green : .secondary, title: s.name, detail: s.detail, bad: s.crashing,
                busy: store.busy.contains(s.id), open: site(s).map { url in { NSWorkspace.shared.open(url) } },
                ignore: { store.ignore(s.ignoreID, title: s.name) }) {
                if s.isOn, s.saved == nil, s.folder != nil {
                    Button("Save") { editing = draft(s) }.help("Save this server so Kip can start it later").keyboardPress { editing = draft(s) }
                }
                if let saved = s.saved {
                    let log = { _ = NSWorkspace.shared.open(Servers.logFile(saved)) }
                    Button("Log", systemImage: "doc.text", action: log).labelStyle(.iconOnly).help("Show log").keyboardPress(log)
                    Button("Edit", systemImage: "pencil") { editing = saved }.labelStyle(.iconOnly).help("Edit").keyboardPress { editing = saved }
                }
            } fixed: {
                Toggle(s.name, isOn: Binding(get: { s.isOn }, set: { _ in Task { await store.toggle(s) } }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(.green)
            }
        }
    }

    private func site(_ s: Server) -> URL? {
        guard case .process = s.kind, let port = s.webPort else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    private func draft(_ s: Server) -> SavedServer {
        SavedServer(name: s.name, folder: s.folder ?? "", command: s.folder.map(Servers.guessCommand) ?? "", port: s.ports.first ?? 3000)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(store.message ?? "\(store.shownServers.filter { $0.isOn && !$0.crashing }.count) running").foregroundStyle(.secondary).lineLimit(3).help(store.message ?? "")
            if let id = store.undoID { Button("Undo") { store.unignore(id) }.buttonStyle(.plain).fontWeight(.medium) }
            Spacer()
            Button { Task { await store.sync() } } label: {
                Label("Sync", systemImage: "arrow.clockwise").opacity(store.syncing ? 0 : 1)
                    .overlay { if store.syncing { ProgressView().controlSize(.small) } }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).disabled(store.syncing).keyboardShortcut("r").help(store.updatedText)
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
                Toggle("Show number in the menu bar", isOn: Binding(get: { store.showsNumber }, set: { store.setShowsNumber($0) }))
                if store.showsNumber {
                    Picker("Check every", selection: Binding(get: { store.minutes }, set: { store.setMinutes($0) })) {
                        ForEach(Store.minuteChoices, id: \.self) { Text($0 == 1 ? "1 minute" : $0 == 60 ? "1 hour" : "\($0) minutes").tag($0) }
                    }
                }
                Toggle("Open at login", isOn: Binding(get: { store.opensAtLogin }, set: { store.setOpensAtLogin($0) }))
                Divider()
                Button("Version \(Kip.version)") { NSWorkspace.shared.open(Kip.releases) }.help("See what is new")
                Button("Quit Kip") { NSApp.terminate(nil) }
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
    @State private var checking: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.plane == nil ? "Connect Plane" : "Plane settings").font(.system(size: 15, weight: .semibold))
            if let plane = store.plane { Text("Connected to \(plane.workspace).").font(.system(size: 13)) }
            Text("In Plane, open Profile settings, then Personal Access Tokens, and add a token. It can do anything you can do in Plane. Kip keeps it in your Mac's keychain.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            label("Workspace name or link")
            TextField("app.plane.so/your-workspace", text: $workspace).textFieldStyle(.roundedBorder)
            label("API token")
            SecureField("Paste the token", text: $key).textFieldStyle(.roundedBorder)
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if store.plane != nil { Button("Disconnect") { checking?.cancel(); Task { await store.disconnectPlane() }; close() }.panelButton() }
                Spacer()
                if checking != nil { ProgressView().controlSize(.small) }
                Button("Cancel") { checking?.cancel(); close() }.panelButton()
                Button("Connect", action: connect).panelButton(main: true).disabled(!ready)
            }
        }
        .padding(16)
        .onAppear { workspace = store.plane?.workspace ?? "" }
    }

    private var ready: Bool { !workspace.isEmpty && !key.isEmpty && checking == nil }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, -8)
    }

    private func connect() {
        error = nil
        checking = Task {
            do {
                try await store.connect(Plane(workspace: workspace, key: key), key: key)
                key = ""
                close()
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            checking = nil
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
