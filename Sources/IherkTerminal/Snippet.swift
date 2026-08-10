import Foundation

/// A user-saved command that can be pasted into the focused terminal pane.
/// Kept intentionally minimal — a name, the command text itself, and when
/// it was added.
struct Snippet: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var command: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.createdAt = createdAt
    }
}
