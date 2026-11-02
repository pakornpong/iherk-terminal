import SwiftUI
import Foundation

/// A user-editable keyboard shortcut. A single character key plus any
/// combination of ⌘ / ⇧ / ⌥ / ⌃ modifiers.
struct KeyBinding: Codable, Hashable {
    var key: String   // single character, lowercase
    var command: Bool
    var shift: Bool
    var option: Bool
    var control: Bool

    init(
        key: String,
        command: Bool = false,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) {
        self.key = key.lowercased()
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    var modifiers: EventModifiers {
        var m: EventModifiers = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        return m
    }

    var keyEquivalent: KeyEquivalent {
        // `Character(_: String)` traps on anything but a single grapheme, so
        // take the first one rather than trusting the stored value.
        KeyEquivalent(key.first ?? " ")
    }

    var display: String {
        var parts: [String] = []
        if control { parts.append("⌃") }
        if option  { parts.append("⌥") }
        if shift   { parts.append("⇧") }
        if command { parts.append("⌘") }
        parts.append(key.uppercased())
        return parts.joined()
    }

    var parseText: String {
        var parts: [String] = []
        if command { parts.append("cmd") }
        if shift { parts.append("shift") }
        if option { parts.append("opt") }
        if control { parts.append("ctrl") }
        parts.append(key)
        return parts.joined(separator: "+")
    }

    /// Parses strings like `"cmd+shift+t"` or `"cmd+w"` — tokens can also be
    /// symbol characters (⌘ ⇧ ⌥ ⌃).
    static func parse(_ raw: String) -> KeyBinding? {
        let tokens = raw
            .lowercased()
            .split(whereSeparator: { $0 == "+" || $0 == "-" || $0 == " " })
            .map(String.init)
        guard !tokens.isEmpty else { return nil }

        var kb = KeyBinding(key: "")
        for token in tokens {
            switch token {
            case "cmd", "command", "⌘": kb.command = true
            case "shift", "⇧":            kb.shift = true
            case "opt", "option", "alt", "⌥": kb.option = true
            case "ctrl", "control", "⌃": kb.control = true
            default:
                guard token.count == 1 else { return nil }
                kb.key = token
            }
        }
        return kb.key.isEmpty ? nil : kb
    }
}

/// The set of user-configurable shortcuts across the app.
@MainActor
final class ShortcutStore: ObservableObject {
    @Published var newConnection: KeyBinding {
        didSet { save() }
    }
    @Published var closePane: KeyBinding {
        didSet { save() }
    }
    @Published var splitRight: KeyBinding {
        didSet { save() }
    }
    @Published var splitDown: KeyBinding {
        didSet { save() }
    }
    @Published var toggleSnippets: KeyBinding {
        didSet { save() }
    }

    static let defaults = Defaults(
        newConnection: KeyBinding(key: "n", command: true),
        closePane: KeyBinding(key: "w", command: true),
        splitRight: KeyBinding(key: "d", command: true),
        splitDown: KeyBinding(key: "d", command: true, shift: true),
        toggleSnippets: KeyBinding(key: "s", command: true, shift: true)
    )

    struct Defaults {
        let newConnection: KeyBinding
        let closePane: KeyBinding
        let splitRight: KeyBinding
        let splitDown: KeyBinding
        let toggleSnippets: KeyBinding
    }

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iherk-terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("shortcuts.json")
    }()

    init() {
        // Start with defaults; load overwrites what's found in the file.
        newConnection = Self.defaults.newConnection
        closePane = Self.defaults.closePane
        splitRight = Self.defaults.splitRight
        splitDown = Self.defaults.splitDown
        toggleSnippets = Self.defaults.toggleSnippets
        load()
    }

    func resetToDefaults() {
        newConnection = Self.defaults.newConnection
        closePane = Self.defaults.closePane
        splitRight = Self.defaults.splitRight
        splitDown = Self.defaults.splitDown
        toggleSnippets = Self.defaults.toggleSnippets
    }

    // MARK: Persistence

    private struct Payload: Codable {
        var newConnection: KeyBinding
        var closePane: KeyBinding
        var splitRight: KeyBinding
        var splitDown: KeyBinding
        var toggleSnippets: KeyBinding
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        newConnection = payload.newConnection
        closePane = payload.closePane
        splitRight = payload.splitRight
        splitDown = payload.splitDown
        toggleSnippets = payload.toggleSnippets
    }

    private func save() {
        let payload = Payload(
            newConnection: newConnection,
            closePane: closePane,
            splitRight: splitRight,
            splitDown: splitDown,
            toggleSnippets: toggleSnippets
        )
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
