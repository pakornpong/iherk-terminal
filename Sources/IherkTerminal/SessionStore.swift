import Foundation
import Combine

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var tabs: [SessionTab] = [] {
        didSet { scheduleSaveTabs() }
    }
    @Published private(set) var controllers: [UUID: SessionController] = [:]
    @Published private(set) var savedLayouts: [SavedLayout] = [] {
        didSet { scheduleSaveLayouts() }
    }

    private let baseDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iherk-terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    private var layoutURL: URL { baseDir.appendingPathComponent("layout.json") }
    private var savedLayoutsURL: URL { baseDir.appendingPathComponent("layouts.json") }

    private var tabsSaveDebounce: Task<Void, Never>?
    private var layoutsSaveDebounce: Task<Void, Never>?

    init() {
        loadTabsFromDisk()
        loadSavedLayoutsFromDisk()
    }

    // MARK: Lookup

    func controller(for sessionID: UUID) -> SessionController? { controllers[sessionID] }
    func tab(id: UUID) -> SessionTab? { tabs.first { $0.id == id } }
    func tab(containing sessionID: UUID) -> SessionTab? {
        tabs.first { $0.root.allLeafIDs.contains(sessionID) }
    }

    // MARK: Tab lifecycle

    @discardableResult
    func openTab(_ connection: Connection, autoConnect: Bool = true) -> SessionTab {
        let controller = makeController(for: connection, autoConnect: autoConnect)
        var tab = SessionTab(
            connectionID: connection.id,
            root: .leaf(sessionID: controller.id),
            focusedSessionID: controller.id
        )
        tab.sessionConnections[controller.id] = connection.id
        tabs.append(tab)
        return tab
    }

    func renameTab(_ tabID: UUID, name: String?) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        tabs[idx].customName = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    func closeTab(_ tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        for sid in tabs[idx].root.allLeafIDs {
            controllers[sid]?.disconnect()
            controllers.removeValue(forKey: sid)
        }
        tabs.remove(at: idx)
    }

    func moveTab(from source: Int, to destination: Int) {
        guard source >= 0, source < tabs.count,
              destination >= 0, destination <= tabs.count,
              source != destination else { return }
        let tab = tabs.remove(at: source)
        let adjusted = source < destination ? destination - 1 : destination
        tabs.insert(tab, at: max(0, min(adjusted, tabs.count)))
    }

    // MARK: Pane lifecycle

    func splitPane(
        inTab tabID: UUID,
        targetSessionID: UUID,
        axis: PaneAxis,
        connection: Connection,
        newPaneOnFirstSide: Bool = false
    ) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let newController = makeController(for: connection, autoConnect: true)
        let target: Pane = .leaf(sessionID: targetSessionID)
        let newLeaf: Pane = .leaf(sessionID: newController.id)
        let split: Pane = newPaneOnFirstSide
            ? .split(id: UUID(), axis: axis, first: newLeaf, second: target, ratio: 0.5)
            : .split(id: UUID(), axis: axis, first: target, second: newLeaf, ratio: 0.5)
        if let newRoot = tabs[idx].root.replacingLeaf(sessionID: targetSessionID, with: split) {
            tabs[idx].root = newRoot
            tabs[idx].focusedSessionID = newController.id
            tabs[idx].sessionConnections[newController.id] = connection.id
        }
    }

    func movePane(
        sourceSessionID: UUID,
        targetSessionID: UUID,
        axis: PaneAxis,
        newOnFirstSide: Bool
    ) {
        guard sourceSessionID != targetSessionID else { return }
        guard let sourceTab = tab(containing: sourceSessionID),
              let targetTab = tab(containing: targetSessionID),
              sourceTab.id == targetTab.id else { return }
        guard let idx = tabs.firstIndex(where: { $0.id == sourceTab.id }) else { return }
        guard let afterRemoval = tabs[idx].root.removingLeaf(sessionID: sourceSessionID) else { return }

        let sourceLeaf: Pane = .leaf(sessionID: sourceSessionID)
        let targetLeaf: Pane = .leaf(sessionID: targetSessionID)
        let split: Pane = newOnFirstSide
            ? .split(id: UUID(), axis: axis, first: sourceLeaf, second: targetLeaf, ratio: 0.5)
            : .split(id: UUID(), axis: axis, first: targetLeaf, second: sourceLeaf, ratio: 0.5)
        guard let newRoot = afterRemoval.replacingLeaf(sessionID: targetSessionID, with: split) else {
            return
        }
        tabs[idx].root = newRoot
        tabs[idx].focusedSessionID = sourceSessionID
    }

    func focusPane(inTab tabID: UUID, sessionID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if tabs[idx].focusedSessionID != sessionID {
            tabs[idx].focusedSessionID = sessionID
        }
    }

    func updateSplitRatio(inTab tabID: UUID, splitID: UUID, ratio: Double) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[idx].root = tabs[idx].root.updatingRatio(splitID: splitID, ratio: ratio)
    }

    func closePane(inTab tabID: UUID, sessionID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        controllers[sessionID]?.disconnect()
        controllers.removeValue(forKey: sessionID)
        tabs[idx].paneStartupOverrides.removeValue(forKey: sessionID)
        tabs[idx].sessionConnections.removeValue(forKey: sessionID)
        if let newRoot = tabs[idx].root.removingLeaf(sessionID: sessionID) {
            tabs[idx].root = newRoot
            if !newRoot.allLeafIDs.contains(tabs[idx].focusedSessionID) {
                tabs[idx].focusedSessionID = newRoot.firstLeafID
            }
        } else {
            tabs.remove(at: idx)
        }
    }

    func closeAll(forConnection connectionID: UUID) {
        let tabIDs = tabs.filter { $0.connectionID == connectionID }.map(\.id)
        tabIDs.forEach { closeTab($0) }
    }

    // MARK: Startup command override

    func setStartupCommandOverride(inTab tabID: UUID, sessionID: UUID, override: String?) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let trimmed = override?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            tabs[idx].paneStartupOverrides[sessionID] = trimmed
        } else {
            tabs[idx].paneStartupOverrides.removeValue(forKey: sessionID)
        }
        controllers[sessionID]?.overrideStartupCommand = tabs[idx].paneStartupOverrides[sessionID]
    }

    // MARK: Saved layouts

    /// Snapshot the given live tab and add it to Saved Layouts under `name`.
    @discardableResult
    func saveAsLayout(tabID: UUID, name: String) -> SavedLayout? {
        guard let tab = tab(id: tabID) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = trimmed.isEmpty ? (tab.customName ?? "Untitled") : trimmed
        let layout = SavedLayout(name: final, template: tab)
        savedLayouts.append(layout)
        return layout
    }

    func deleteLayout(_ id: UUID) {
        savedLayouts.removeAll { $0.id == id }
    }

    func renameLayout(_ id: UUID, name: String) {
        guard let idx = savedLayouts.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { savedLayouts[idx].name = trimmed }
    }

    @discardableResult
    func openLayout(_ id: UUID, using connections: [Connection]) -> UUID? {
        guard let layout = savedLayouts.first(where: { $0.id == id }) else { return nil }
        return materializeTab(from: layout.template, using: connections, nameOverride: layout.name)
    }

    // MARK: Restore (app launch)

    func restore(using connections: [Connection]) {
        var keptTabs: [SessionTab] = []
        for tab in tabs {
            var anyLive = false
            for sid in tab.root.allLeafIDs {
                let cid = tab.sessionConnections[sid] ?? tab.connectionID
                guard let connection = connections.first(where: { $0.id == cid }) else { continue }
                if controllers[sid] == nil {
                    let c = SessionController(id: sid, connectionID: connection.id)
                    if let override = tab.paneStartupOverrides[sid] {
                        c.overrideStartupCommand = override
                    }
                    controllers[sid] = c
                    c.connect(connection)
                }
                anyLive = true
            }
            if anyLive { keptTabs.append(tab) }
        }
        if keptTabs.count != tabs.count { tabs = keptTabs }
    }

    // MARK: Materialize a tab from a template (shared by openLayout)

    /// Build a live tab from a template (SessionTab used as blueprint).
    /// Every leaf sessionID is remapped to a fresh UUID so a template can be
    /// materialized multiple times without id collisions. Each pane's
    /// controller is created and auto-connected. Returns the new tab's id
    /// or nil if no leaf could resolve to a connection.
    @discardableResult
    private func materializeTab(
        from template: SessionTab,
        using connections: [Connection],
        nameOverride: String? = nil
    ) -> UUID? {
        var oldToNew: [UUID: UUID] = [:]
        for oldSid in template.root.allLeafIDs {
            oldToNew[oldSid] = UUID()
        }
        let newRoot = remap(template.root, using: oldToNew)

        var newSessionConnections: [UUID: UUID] = [:]
        var newOverrides: [UUID: String] = [:]
        for (oldSid, newSid) in oldToNew {
            if let cid = template.sessionConnections[oldSid] {
                newSessionConnections[newSid] = cid
            }
            if let cmd = template.paneStartupOverrides[oldSid] {
                newOverrides[newSid] = cmd
            }
        }

        var anyConnected = false
        for sid in newRoot.allLeafIDs {
            let cid = newSessionConnections[sid] ?? template.connectionID
            guard let connection = connections.first(where: { $0.id == cid }) else { continue }
            let controller = SessionController(id: sid, connectionID: connection.id)
            if let override = newOverrides[sid] {
                controller.overrideStartupCommand = override
            }
            controllers[sid] = controller
            controller.connect(connection)
            anyConnected = true
        }
        guard anyConnected else { return nil }

        let newTab = SessionTab(
            id: UUID(),
            connectionID: template.connectionID,
            root: newRoot,
            focusedSessionID: newRoot.firstLeafID,
            customName: nameOverride ?? template.customName,
            paneStartupOverrides: newOverrides,
            sessionConnections: newSessionConnections
        )
        tabs.append(newTab)
        return newTab.id
    }

    private func remap(_ pane: Pane, using mapping: [UUID: UUID]) -> Pane {
        switch pane {
        case .leaf(let sid):
            return .leaf(sessionID: mapping[sid] ?? sid)
        case .split(_, let axis, let a, let b, let ratio):
            return .split(
                id: UUID(),
                axis: axis,
                first: remap(a, using: mapping),
                second: remap(b, using: mapping),
                ratio: ratio
            )
        }
    }

    // MARK: private

    private func makeController(for connection: Connection, autoConnect: Bool) -> SessionController {
        let c = SessionController(connectionID: connection.id)
        controllers[c.id] = c
        if autoConnect { c.connect(connection) }
        return c
    }

    // MARK: Persistence

    private func scheduleSaveTabs() {
        tabsSaveDebounce?.cancel()
        tabsSaveDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.saveTabsToDisk()
        }
    }

    private func scheduleSaveLayouts() {
        layoutsSaveDebounce?.cancel()
        layoutsSaveDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.saveLayoutsToDisk()
        }
    }

    private func saveTabsToDisk() {
        do {
            let data = try JSONEncoder().encode(tabs)
            try data.write(to: layoutURL, options: .atomic)
        } catch {
            NSLog("iherk[store]: save tabs failed \(error)")
        }
    }

    private func saveLayoutsToDisk() {
        do {
            let data = try JSONEncoder().encode(savedLayouts)
            try data.write(to: savedLayoutsURL, options: .atomic)
        } catch {
            NSLog("iherk[store]: save layouts failed \(error)")
        }
    }

    private func loadTabsFromDisk() {
        guard let data = try? Data(contentsOf: layoutURL) else { return }
        do {
            tabs = try JSONDecoder().decode([SessionTab].self, from: data)
        } catch {
            NSLog("iherk[store]: load tabs failed \(error)")
        }
    }

    private func loadSavedLayoutsFromDisk() {
        guard let data = try? Data(contentsOf: savedLayoutsURL) else { return }
        do {
            savedLayouts = try JSONDecoder().decode([SavedLayout].self, from: data)
        } catch {
            NSLog("iherk[store]: load layouts failed \(error)")
        }
    }
}
