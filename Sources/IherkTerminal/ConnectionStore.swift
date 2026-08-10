import Foundation

@MainActor
final class ConnectionStore: ObservableObject {
    @Published var connections: [Connection] = []

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iherk-terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("connections.json")
    }()

    init() { load() }

    func add(_ c: Connection) { connections.append(c); save() }
    func remove(_ c: Connection) { connections.removeAll { $0.id == c.id }; save() }
    func update(_ c: Connection) {
        if let idx = connections.firstIndex(where: { $0.id == c.id }) {
            connections[idx] = c; save()
        }
    }

    @discardableResult
    func duplicate(_ c: Connection) -> Connection {
        var copy = c
        copy.id = UUID()
        copy.name = c.name + " (copy)"
        if let idx = connections.firstIndex(where: { $0.id == c.id }) {
            connections.insert(copy, at: idx + 1)
        } else {
            connections.append(copy)
        }
        save()
        return copy
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([Connection].self, from: data) else { return }
        connections = items
    }
    private func save() {
        guard let data = try? JSONEncoder().encode(connections) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
