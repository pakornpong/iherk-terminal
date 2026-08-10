import SwiftUI
import UniformTypeIdentifiers

struct SessionTabBar: View {
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var connections: ConnectionStore
    @Binding var selection: UUID?
    /// Called when the user picks "Save as Layout…" from a tab's context menu.
    /// The container is expected to prompt for a name and call
    /// `SessionStore.saveAsLayout(...)`.
    var onSaveAsLayout: (UUID) -> Void = { _ in }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(sessions.tabs) { tab in
                    TabPill(
                        tab: tab,
                        title: title(for: tab),
                        aggregatedStatus: aggregatedStatus(for: tab),
                        isSelected: selection == tab.id,
                        onSelect: { selection = tab.id },
                        onDuplicate: {
                            if let c = connection(for: tab) {
                                let new = sessions.openTab(c)
                                selection = new.id
                            }
                        },
                        onRename: { newName in
                            sessions.renameTab(tab.id, name: newName)
                        },
                        onSaveAsLayout: {
                            onSaveAsLayout(tab.id)
                        },
                        onClose: { close(tab.id) }
                    )
                    .onDrag { NSItemProvider(object: "tab:\(tab.id.uuidString)" as NSString) }
                    .onDrop(
                        of: [.text],
                        delegate: TabDropDelegate(
                            targetID: tab.id,
                            allTabs: sessions.tabs,
                            move: { from, to in sessions.moveTab(from: from, to: to) }
                        )
                    )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .frame(height: 36)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(Divider().opacity(0.4), alignment: .bottom)
    }

    private func title(for tab: SessionTab) -> String {
        let base = tab.customName ?? connection(for: tab)?.name ?? "Session"
        let paneCount = tab.root.allLeafIDs.count
        return paneCount > 1 ? "\(base) (\(paneCount))" : base
    }

    private func connection(for tab: SessionTab) -> Connection? {
        connections.connections.first { $0.id == tab.connectionID }
    }

    /// Aggregate status across all leaves in the tab (worst-case wins).
    private func aggregatedStatus(for tab: SessionTab) -> SessionController.Status {
        var seen: [SessionController.Status] = []
        for sid in tab.root.allLeafIDs {
            if let c = sessions.controller(for: sid) { seen.append(c.status) }
        }
        if seen.contains(where: { if case .connecting = $0 { return true } else { return false } }) {
            return .connecting
        }
        if seen.contains(where: { if case .connected = $0 { return true } else { return false } }) {
            return .connected
        }
        if seen.contains(where: { if case .exited = $0 { return true } else { return false } }) {
            return .exited(nil)
        }
        return .idle
    }

    private func close(_ id: UUID) {
        let wasSelected = (selection == id)
        let idx = sessions.tabs.firstIndex { $0.id == id }
        sessions.closeTab(id)
        if wasSelected {
            let remaining = sessions.tabs
            if remaining.isEmpty {
                selection = nil
            } else if let idx {
                selection = remaining[min(idx, remaining.count - 1)].id
            } else {
                selection = remaining.first?.id
            }
        }
    }
}

private struct TabDropDelegate: DropDelegate {
    let targetID: UUID
    let allTabs: [SessionTab]
    let move: (Int, Int) -> Void

    func performDrop(info: DropInfo) -> Bool {
        guard let item = info.itemProviders(for: [.text]).first else { return false }
        item.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String else { return }
            let uuidStr = raw.hasPrefix("tab:") ? String(raw.dropFirst("tab:".count)) : raw
            guard let sourceID = UUID(uuidString: uuidStr) else { return }
            DispatchQueue.main.async {
                guard let from = allTabs.firstIndex(where: { $0.id == sourceID }),
                      let to = allTabs.firstIndex(where: { $0.id == targetID }) else { return }
                move(from, to)
            }
        }
        return true
    }
}

private struct TabPill: View {
    let tab: SessionTab
    let title: String
    let aggregatedStatus: SessionController.Status
    let isSelected: Bool
    let onSelect: () -> Void
    let onDuplicate: () -> Void
    let onRename: (String) -> Void
    let onSaveAsLayout: () -> Void
    let onClose: () -> Void

    @State private var hovering = false
    @State private var isRenaming = false
    @State private var draftName = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            StatusIndicator(status: aggregatedStatus)
            if isRenaming {
                TextField("", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minWidth: 60)
                    .focused($renameFocused)
                    .onSubmit { commitRename() }
                    .onExitCommand { cancelRename() }
                    .onChange(of: renameFocused) { _, focused in
                        if !focused && isRenaming { commitRename() }
                    }
            } else {
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .padding(2)
            }
            .buttonStyle(.plain)
            .opacity(hovering || isSelected ? 0.8 : 0.0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected
                      ? Color.accentColor.opacity(0.20)
                      : Color.gray.opacity(hovering ? 0.14 : 0.0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { beginRename() }
        .onTapGesture(count: 1) { onSelect() }
        .contextMenu {
            Button("Rename…") { beginRename() }
            Button("Save as Layout…") { onSaveAsLayout() }
            Button("Duplicate Tab") { onDuplicate() }
            Divider()
            Button("Close", role: .destructive) { onClose() }
        }
        .help(title)
    }

    private func beginRename() {
        draftName = title
        isRenaming = true
        // Focus the field on the next runloop tick so SwiftUI has time to
        // mount the TextField before we ask for focus.
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitRename() {
        guard isRenaming else { return }
        isRenaming = false
        renameFocused = false
        onRename(draftName)
    }

    private func cancelRename() {
        isRenaming = false
        renameFocused = false
    }
}

private struct StatusIndicator: View {
    let status: SessionController.Status

    var body: some View {
        Group {
            switch status {
            case .connected: Circle().fill(Color.green)
            case .connecting: Circle().fill(Color.yellow)
            case .exited: Circle().fill(Color.orange)
            case .idle: Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1)
            }
        }
        .frame(width: 7, height: 7)
    }
}
