import Foundation

enum PaneAxis: String, Codable, Equatable {
    case horizontal  // panes side-by-side (draggable vertical divider)
    case vertical    // panes stacked top-bottom (draggable horizontal divider)
}

indirect enum Pane: Identifiable, Equatable, Codable {
    case leaf(sessionID: UUID)
    case split(id: UUID, axis: PaneAxis, first: Pane, second: Pane, ratio: Double)

    var id: UUID {
        switch self {
        case .leaf(let sid): return sid
        case .split(let id, _, _, _, _): return id
        }
    }

    var allLeafIDs: [UUID] {
        switch self {
        case .leaf(let sid): return [sid]
        case .split(_, _, let a, let b, _): return a.allLeafIDs + b.allLeafIDs
        }
    }

    var firstLeafID: UUID {
        switch self {
        case .leaf(let sid): return sid
        case .split(_, _, let a, _, _): return a.firstLeafID
        }
    }

    func replacingLeaf(sessionID: UUID, with replacement: Pane) -> Pane? {
        switch self {
        case .leaf(let sid):
            return sid == sessionID ? replacement : nil
        case .split(let id, let axis, let a, let b, let ratio):
            if let na = a.replacingLeaf(sessionID: sessionID, with: replacement) {
                return .split(id: id, axis: axis, first: na, second: b, ratio: ratio)
            }
            if let nb = b.replacingLeaf(sessionID: sessionID, with: replacement) {
                return .split(id: id, axis: axis, first: a, second: nb, ratio: ratio)
            }
            return nil
        }
    }

    /// Remove a leaf; collapse split if only one child remains.
    func removingLeaf(sessionID: UUID) -> Pane? {
        switch self {
        case .leaf(let sid):
            return sid == sessionID ? nil : self
        case .split(let id, let axis, let a, let b, let ratio):
            let na = a.removingLeaf(sessionID: sessionID)
            let nb = b.removingLeaf(sessionID: sessionID)
            if let na, let nb {
                return .split(id: id, axis: axis, first: na, second: nb, ratio: ratio)
            }
            return na ?? nb
        }
    }

    func updatingRatio(splitID: UUID, ratio: Double) -> Pane {
        switch self {
        case .leaf: return self
        case .split(let id, let axis, let a, let b, let r):
            if id == splitID {
                return .split(id: id, axis: axis, first: a, second: b, ratio: ratio)
            }
            return .split(
                id: id, axis: axis,
                first: a.updatingRatio(splitID: splitID, ratio: ratio),
                second: b.updatingRatio(splitID: splitID, ratio: ratio),
                ratio: r
            )
        }
    }
}

/// A user-named snapshot of a `SessionTab` topology (splits, connections,
/// startup overrides). Reopening a layout creates fresh session ids so the
/// template can be materialized multiple times side-by-side.
struct SavedLayout: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var template: SessionTab
    var savedAt: Date

    init(id: UUID = UUID(), name: String, template: SessionTab, savedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.template = template
        self.savedAt = savedAt
    }
}

struct SessionTab: Identifiable, Equatable, Codable {
    let id: UUID
    /// The connection this tab was originally opened from — used for the tab
    /// title and duplicate action. Individual panes may point at different
    /// connections (see `sessionConnections`).
    var connectionID: UUID
    var root: Pane
    var focusedSessionID: UUID
    /// Overrides the connection's name in the tab bar when set.
    var customName: String?
    /// Per-leaf startup command override, keyed by leaf sessionID.
    /// If a leaf has an entry, it wins over its connection's `startupCommand`.
    var paneStartupOverrides: [UUID: String] = [:]
    /// Per-leaf connection reference, keyed by leaf sessionID. Needed because
    /// a single tab can host panes for different connections (via drag from
    /// the sidebar). Persisted so restore knows which connection each pane
    /// should ssh into.
    var sessionConnections: [UUID: UUID] = [:]

    init(
        id: UUID = UUID(),
        connectionID: UUID,
        root: Pane,
        focusedSessionID: UUID,
        customName: String? = nil,
        paneStartupOverrides: [UUID: String] = [:],
        sessionConnections: [UUID: UUID] = [:]
    ) {
        self.id = id
        self.connectionID = connectionID
        self.root = root
        self.focusedSessionID = focusedSessionID
        self.customName = customName
        self.paneStartupOverrides = paneStartupOverrides
        self.sessionConnections = sessionConnections
    }
}
