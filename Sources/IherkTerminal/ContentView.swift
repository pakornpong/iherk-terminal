import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: ConnectionStore
    @EnvironmentObject var sessions: SessionStore
    @State private var selectedTab: UUID?
    @State private var showingNew = false
    @State private var editing: Connection?
    @State private var savingLayoutFor: SavingLayoutContext?
    @State private var renamingLayout: SavedLayout?
    @State private var showingSnippets: Bool = false
    @State private var newLocalConnection = false
    @EnvironmentObject var snippets: SnippetStore
    @EnvironmentObject var accessibility: AccessibilityStore

    struct SavingLayoutContext: Identifiable {
        let id: UUID  // the tab id to snapshot
        let defaultName: String
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .inspector(isPresented: $showingSnippets) {
            SnippetsPanel(onSend: sendToFocusedPane)
                .inspectorColumnWidth(min: 240, ideal: 300, max: 480)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingSnippets.toggle()
                } label: {
                    Image(systemName: showingSnippets ? "sidebar.trailing" : "sidebar.right")
                }
                .help("Toggle Snippets")
            }
        }
        .navigationTitle(mainTitle)
        .navigationSubtitle(subtitle)
        .task {
            sessions.restore(using: store.connections)
            // Grants belong to panes; drop the ones whose pane did not come
            // back so Settings lists only what is really exposed.
            accessibility.prune(keeping: Set(sessions.tabs.flatMap(\.root.allLeafIDs)))
            if selectedTab == nil {
                selectedTab = sessions.tabs.last?.id
            }
        }
        .sheet(isPresented: $showingNew) {
            ConnectionEditor(mode: .create) { store.add($0) }
        }
        .sheet(isPresented: $newLocalConnection) {
            ConnectionEditor(mode: .createLocal) { store.add($0) }
        }
        .sheet(item: $editing) { c in
            ConnectionEditor(mode: .edit(c)) { store.update($0) }
        }
        .sheet(item: $savingLayoutFor) { ctx in
            NamePromptSheet(
                title: "Save Layout",
                message: "Snapshot the current tab (splits, connections, startup commands) so you can reopen it later.",
                initial: ctx.defaultName,
                submitLabel: "Save",
                onSubmit: { name in
                    sessions.saveAsLayout(tabID: ctx.id, name: name)
                }
            )
        }
        .sheet(item: $renamingLayout) { layout in
            NamePromptSheet(
                title: "Rename Layout",
                message: nil,
                initial: layout.name,
                submitLabel: "Rename",
                onSubmit: { name in
                    sessions.renameLayout(layout.id, name: name)
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .newConnection)) { _ in
            showingNew = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeCurrentTab)) { _ in
            handleCloseShortcut()
        }
        .onReceive(NotificationCenter.default.publisher(for: .splitHorizontal)) { _ in
            splitFocused(axis: .horizontal)
        }
        .onReceive(NotificationCenter.default.publisher(for: .splitVertical)) { _ in
            splitFocused(axis: .vertical)
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSnippets)) { _ in
            showingSnippets.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .newLocalTerminal)) { _ in
            openLocalTerminal()
        }
        .onReceive(NotificationCenter.default.publisher(for: .clearTerminal)) { _ in
            clearFocusedTerminal()
        }
    }

    private func openLocalTerminal() {
        // Reuse the first existing local connection; otherwise auto-create one
        // so every ⌘L press opens a new tab rather than piling up templates.
        let local: Connection
        if let existing = store.connections.first(where: { $0.kind == .local }) {
            local = existing
        } else {
            let c = Connection(name: "Local Shell", kind: .local)
            store.add(c)
            local = c
        }
        openNewTab(from: local)
    }

    private func clearFocusedTerminal() {
        guard let tabID = selectedTab,
              let tab = sessions.tab(id: tabID),
              let controller = sessions.controller(for: tab.focusedSessionID)
        else { return }
        // Ctrl+L (form feed) — interactive shells bind this to clear-screen
        // and redraw the prompt cleanly, without confusing shell cursor state.
        let bytes: [UInt8] = [0x0C]
        controller.terminalView.process.send(data: bytes[...])
    }

    // MARK: Sidebar

    // A `List` rather than `ScrollView + LazyVStack`: in a NavigationSplitView
    // sidebar the hand-rolled stack got the titlebar's safe-area inset applied
    // twice when drawing but once when laying out, so every row was painted
    // ~52pt below the region that actually received hover and clicks — the
    // pointer sat on one row while the row under it lit up and opened.
    private var sidebar: some View {
        List {
            Section {
                ForEach(store.connections) { c in
                    SidebarRow(
                        title: c.name,
                        subtitle: c.kind == .local
                            ? "Local Shell"
                            : "\(c.username)@\(c.host):\(c.port)",
                        systemImage: c.kind == .local ? "terminal" : "server.rack",
                        badge: tabCount(for: c.id) > 0 ? "\(tabCount(for: c.id))" : nil,
                        onOpen: { openNewTab(from: c) }
                    )
                    .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .contextMenu {
                        Button("Open New Tab") { openNewTab(from: c) }
                        Divider()
                        Button("Edit…") { editing = c }
                        Button("Duplicate") { store.duplicate(c) }
                        Divider()
                        Button("Delete", role: .destructive) { delete(c) }
                    }
                    .onDrag {
                        NSItemProvider(object: "conn:\(c.id.uuidString)" as NSString)
                    }
                }
            } header: {
                sectionHeader("Connections")
            }

            if !sessions.savedLayouts.isEmpty {
                Section {
                    ForEach(sessions.savedLayouts) { layout in
                        SidebarRow(
                            title: layout.name,
                            subtitle: {
                                let n = layout.template.root.allLeafIDs.count
                                return n > 1 ? "\(n) panes" : "\(n) pane"
                            }(),
                            systemImage: "square.on.square",
                            badge: nil,
                            onOpen: { openLayout(layout) }
                        )
                        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button("Open") { openLayout(layout) }
                            Button("Rename…") { renamingLayout = layout }
                            Divider()
                            Button("Delete", role: .destructive) {
                                sessions.deleteLayout(layout.id)
                            }
                        }
                    }
                } header: {
                    sectionHeader("Layouts")
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("iherk-terminal")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("New SSH Connection…") { showingNew = true }
                    Button("New Local Terminal…") { newLocalConnection = true }
                } label: {
                    Label("New", systemImage: "plus")
                }
                .help("New Connection")
            }
        }
    }

    private var mainTitle: String {
        if let tabID = selectedTab, let tab = sessions.tab(id: tabID) {
            return tab.customName
                ?? store.connections.first { $0.id == tab.connectionID }?.name
                ?? "iherk-terminal"
        }
        return "iherk-terminal"
    }

    private var subtitle: String {
        guard let tabID = selectedTab,
              let tab = sessions.tab(id: tabID),
              let controller = sessions.controller(for: tab.focusedSessionID),
              let c = store.connections.first(where: { $0.id == controller.connectionID })
        else { return "" }
        return "\(c.username)@\(c.host):\(c.port)"
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        VStack(spacing: 0) {
            if !sessions.tabs.isEmpty {
                SessionTabBar(
                    selection: $selectedTab,
                    onSaveAsLayout: { tabID in
                        let name = sessions.tab(id: tabID)?.customName
                            ?? store.connections.first { $0.id == sessions.tab(id: tabID)?.connectionID }?.name
                            ?? "Untitled"
                        savingLayoutFor = SavingLayoutContext(id: tabID, defaultName: name)
                    }
                )
            }

            if let tabID = selectedTab, let tab = sessions.tab(id: tabID) {
                PaneView(tabID: tabID, pane: tab.root, focusedSessionID: tab.focusedSessionID)
                    .padding(6)
                    .background(Color(nsColor: .underPageBackgroundColor))
            } else {
                ContentUnavailableView(
                    "No Session",
                    systemImage: "terminal",
                    description: Text("Double-click a saved connection to open a new tab.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: sessions.tabs.map(\.id)) { _, ids in
            if let sel = selectedTab, !ids.contains(sel) {
                selectedTab = ids.last
            }
            if selectedTab == nil {
                selectedTab = ids.last
            }
        }
    }

    // MARK: Actions

    private func openNewTab(from c: Connection) {
        let tab = sessions.openTab(c)
        selectedTab = tab.id
    }

    private func openLayout(_ layout: SavedLayout) {
        if let id = sessions.openLayout(layout.id, using: store.connections) {
            selectedTab = id
        }
    }

    private func delete(_ c: Connection) {
        sessions.closeAll(forConnection: c.id)
        store.remove(c)
    }

    private func tabCount(for id: UUID) -> Int {
        sessions.tabs.reduce(0) { $0 + ($1.connectionID == id ? 1 : 0) }
    }

    private func handleCloseShortcut() {
        guard let tabID = selectedTab, let tab = sessions.tab(id: tabID) else { return }
        sessions.closePane(inTab: tabID, sessionID: tab.focusedSessionID)
    }

    private func sendToFocusedPane(_ snippet: Snippet) {
        guard let tabID = selectedTab,
              let tab = sessions.tab(id: tabID),
              let controller = sessions.controller(for: tab.focusedSessionID)
        else { return }
        let payload = snippet.command.hasSuffix("\n") ? snippet.command : (snippet.command + "\n")
        let bytes = Array(payload.utf8)
        controller.terminalView.process.send(data: bytes[...])
    }

    private func splitFocused(axis: PaneAxis) {
        guard let tabID = selectedTab,
              let tab = sessions.tab(id: tabID),
              let c = store.connections.first(where: { $0.id == tab.connectionID })
        else { return }
        sessions.splitPane(
            inTab: tabID,
            targetSessionID: tab.focusedSessionID,
            axis: axis,
            connection: c
        )
    }
}

private struct SidebarRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let badge: String?
    let onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.gray.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { onOpen() }
    }
}

private struct NamePromptSheet: View {
    let title: String
    let message: String?
    let initial: String
    let submitLabel: String
    let onSubmit: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3).bold()
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            TextField("Name", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { commit() }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(submitLabel) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 400)
        .onAppear {
            text = initial
            DispatchQueue.main.async { focused = true }
        }
    }

    private func commit() {
        onSubmit(text)
        dismiss()
    }
}
