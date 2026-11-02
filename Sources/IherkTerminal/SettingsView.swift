import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var shortcuts: ShortcutStore

    var body: some View {
        TabView {
            shortcutsTab
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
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
