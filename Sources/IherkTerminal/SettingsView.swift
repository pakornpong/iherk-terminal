import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var shortcuts: ShortcutStore
    @EnvironmentObject var accessibility: AccessibilityStore

    var body: some View {
        TabView {
            shortcutsTab
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            AccessibilitySettingsTab()
                .tabItem { Label("Accessibility", systemImage: "figure.wave.circle") }
        }
        .frame(width: 520, height: 380)
    }

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard Shortcuts").font(.title3).bold()
            Text("Format: `cmd+shift+t`, `cmd+w`, `opt+d`. Modifiers: `cmd`, `shift`, `opt`, `ctrl`. Key = single character.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Shortcuts fire from the physical key, so they keep working with any input source (Thai, Russian, kana…) — no need to switch back to English.")
                .font(.caption).foregroundStyle(.secondary)

            Form {
                ShortcutRow(label: "New Connection",
                            binding: Binding(get: { shortcuts.newConnection },
                                             set: { shortcuts.newConnection = $0 }))
                ShortcutRow(label: "Close Pane",
                            binding: Binding(get: { shortcuts.closePane },
                                             set: { shortcuts.closePane = $0 }))
                ShortcutRow(label: "Split Right",
                            binding: Binding(get: { shortcuts.splitRight },
                                             set: { shortcuts.splitRight = $0 }))
                ShortcutRow(label: "Split Down",
                            binding: Binding(get: { shortcuts.splitDown },
                                             set: { shortcuts.splitDown = $0 }))
                ShortcutRow(label: "Toggle Snippets",
                            binding: Binding(get: { shortcuts.toggleSnippets },
                                             set: { shortcuts.toggleSnippets = $0 }))
            }

            Spacer()

            HStack {
                Button("Reset to Defaults") {
                    shortcuts.resetToDefaults()
                }
                Spacer()
                Text("Changes apply immediately.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(20)
    }
}

private struct ShortcutRow: View {
    let label: String
    @Binding var binding: KeyBinding

    @State private var draft: String = ""
    @State private var error: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .frame(width: 140, alignment: .leading)
            TextField("", text: $draft, prompt: Text("e.g. cmd+shift+t"))
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(error ? Color.red : Color.primary)
                .onSubmit(commit)
            Text(binding.display)
                .font(.system(size: 12, design: .monospaced))
                .frame(minWidth: 60, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
        .onAppear { draft = binding.parseText }
        .onChange(of: binding) { _, new in draft = new.parseText }
    }

    private func commit() {
        if let parsed = KeyBinding.parse(draft) {
            binding = parsed
            error = false
        } else {
            error = true
        }
    }
}

/// What the accessibility surface is, what it refuses, and the list of panes
/// it is currently on for — with a way to take it back.
private struct AccessibilitySettingsTab: View {
    @EnvironmentObject var accessibility: AccessibilityStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Accessibility Access").font(.title3).bold()
            Text("Turn this on for a Local Shell pane (right-click its header) to let any app you have granted Accessibility to — a screen reader, a script, an automation client — read what that pane shows on screen and put draft text at its prompt.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 4) {
                    bullet("Nothing is exposed until you turn it on, pane by pane.")
                    bullet("SSH panes can never be turned on — Local Shell only.")
                    bullet("Only the text on screen is readable; scrollback above the fold is not.")
                    bullet("Draft text is typed at the prompt and never submitted. You press Return.")
                    bullet("Reads and writes stop by themselves at a password prompt.")
                    bullet("Snippets, saved connections and identity files are not part of this.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            Text(accessibility.grants.isEmpty ? "No panes are exposed." : "Exposed panes")
                .font(.caption).bold()

            List {
                ForEach(accessibility.grants) { grant in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(grant.label.isEmpty ? "Local Shell" : grant.label)
                                .font(.system(size: 12))
                            Text(grant.id.uuidString)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("Turn Off") { accessibility.revoke(grant.id) }
                    }
                }
            }
            .frame(minHeight: 80)

            HStack {
                Button("Turn Off for All Panes") { accessibility.revokeAll() }
                    .disabled(accessibility.grants.isEmpty)
                Spacer()
            }
        }
        .padding(20)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
