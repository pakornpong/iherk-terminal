import Foundation

@MainActor
final class SnippetStore: ObservableObject {
    @Published private(set) var snippets: [Snippet] = [] {
        didSet { scheduleSave() }
    }

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iherk-terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("snippets.json")
    }()

    private var saveDebounce: Task<Void, Never>?

    init() { load() }

    func add(_ s: Snippet) {
        snippets.append(s)
    }

    func update(_ s: Snippet) {
        if let idx = snippets.firstIndex(where: { $0.id == s.id }) {
            snippets[idx] = s
        }
    }

    func remove(_ id: UUID) {
        snippets.removeAll { $0.id == id }
    }

    func move(from source: Int, to destination: Int) {
        guard source >= 0, source < snippets.count,
              destination >= 0, destination <= snippets.count,
              source != destination else { return }
        let item = snippets.remove(at: source)
        let adjusted = source < destination ? destination - 1 : destination
        snippets.insert(item, at: max(0, min(adjusted, snippets.count)))
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveDebounce?.cancel()
        saveDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([Snippet].self, from: data) else { return }
        snippets = items
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snippets) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
