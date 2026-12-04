import Foundation
import Combine

/// Remembers which panes the user has turned accessibility access on for.
///
/// Absence is the default: a pane that is not in `grants` is not exposed, so a
/// brand-new pane, a restored pane and a pane whose grant was revoked all
/// behave the same way. Grants are persisted next to the app's other state so
/// a user who opted a long-running pane in does not have to do it again after
/// a relaunch — pane session ids survive in `layout.json`, so the grant lands
/// back on the same pane rather than on a stranger.
@MainActor
final class AccessibilityStore: ObservableObject {
    struct Grant: Identifiable, Codable, Equatable {
        /// Pane session id — the same id `SessionTab.root` leaves use.
        let id: UUID
        /// Connection name at the time of the grant, so Settings can list the
        /// grant even when the pane is not currently open.
        var label: String
        var grantedAt: Date
    }

    @Published private(set) var grants: [Grant] = []

    private let fileURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iherk-terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("accessibility.json")
        load()
    }

    func isEnabled(_ sessionID: UUID) -> Bool {
        grants.contains { $0.id == sessionID }
    }

    func setEnabled(_ enabled: Bool, for sessionID: UUID, label: String) {
        if enabled {
            if let index = grants.firstIndex(where: { $0.id == sessionID }) {
                grants[index].label = label
            } else {
                grants.append(Grant(id: sessionID, label: label, grantedAt: Date()))
            }
        } else {
            grants.removeAll { $0.id == sessionID }
        }
        save()
    }

    func revoke(_ sessionID: UUID) {
        setEnabled(false, for: sessionID, label: "")
    }

    /// The panic button in Settings.
    func revokeAll() {
        guard !grants.isEmpty else { return }
        grants.removeAll()
        save()
    }

    /// Drop grants whose pane no longer exists, so the Settings list does not
    /// accumulate ghosts of closed panes.
    func prune(keeping liveSessionIDs: Set<UUID>) {
        let kept = grants.filter { liveSessionIDs.contains($0.id) }
        guard kept.count != grants.count else { return }
        grants = kept
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Grant].self, from: data) else { return }
        grants = decoded
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(grants)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("iherk[a11y]: save grants failed \(error)")
        }
    }
}
