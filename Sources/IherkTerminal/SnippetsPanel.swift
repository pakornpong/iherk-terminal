import SwiftUI

struct SnippetsPanel: View {
    @EnvironmentObject var snippets: SnippetStore
    /// Called with a snippet's command when the user picks it — the container
    /// is expected to write the command into the focused terminal pane.
    var onSend: (Snippet) -> Void

    @State private var editing: SnippetEditContext?
    @State private var query = ""

    struct SnippetEditContext: Identifiable {
        let id = UUID()
        let mode: SnippetEditor.Mode
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            if snippets.snippets.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .frame(minWidth: 240)
        .sheet(item: $editing) { ctx in
            SnippetEditor(mode: ctx.mode) { s in
                switch ctx.mode {
                case .create: snippets.add(s)
                case .edit:   snippets.update(s)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.badge.plus")
                .foregroundStyle(.secondary)
            Text("Snippets")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                editing = SnippetEditContext(mode: .create)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.plain)
            .help("New Snippet")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "text.badge.plus")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text("No snippets yet")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Add Snippet") {
                editing = SnippetEditContext(mode: .create)
            }
            .buttonStyle(.borderless)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if !query.isEmpty {
                    Text("\(filtered.count) match\(filtered.count == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                }
                ForEach(filtered) { snippet in
                    SnippetRow(
                        snippet: snippet,
                        onSend: { onSend(snippet) },
                        onEdit: { editing = SnippetEditContext(mode: .edit(snippet)) },
                        onDelete: { snippets.remove(snippet.id) }
                    )
                    .onDrag {
                        NSItemProvider(object: "snip:\(snippet.id.uuidString)" as NSString)
                    }
                    .onDrop(
                        of: [.text],
                        delegate: SnippetDropDelegate(
                            targetID: snippet.id,
                            allSnippets: snippets.snippets,
                            move: { from, to in snippets.move(from: from, to: to) }
                        )
                    )
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .searchable(text: $query, placement: .automatic, prompt: Text("Filter"))
    }

    private var filtered: [Snippet] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return snippets.snippets }
        return snippets.snippets.filter {
            $0.name.lowercased().contains(q) || $0.command.lowercased().contains(q)
        }
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    let onSend: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @State private var justSent = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(snippet.command)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if hovering || justSent {
                Button(action: send) {
                    Image(systemName: justSent ? "checkmark" : "paperplane.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(4)
                        .background(
                            Circle().fill(
                                justSent
                                    ? Color.accentColor.opacity(0.85)
                                    : Color.accentColor.opacity(0.2)
                            )
                        )
                        .foregroundStyle(justSent ? Color.white : Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Send to focused pane")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(background)
        )
        .scaleEffect(justSent ? 0.98 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { send() }
        .contextMenu {
            Button("Send to Focused Pane") { send() }
            Divider()
            Button("Edit…") { onEdit() }
            Button("Delete", role: .destructive) { onDelete() }
        }
        .help(snippet.command)
    }

    private var background: Color {
        if justSent { return Color.accentColor.opacity(0.28) }
        if hovering { return Color.gray.opacity(0.18) }
        return Color.clear
    }

    private func send() {
        onSend()
        withAnimation(.easeIn(duration: 0.12)) { justSent = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            withAnimation(.easeOut(duration: 0.25)) { justSent = false }
        }
    }
}

private struct SnippetDropDelegate: DropDelegate {
    let targetID: UUID
    let allSnippets: [Snippet]
    let move: (Int, Int) -> Void

    func performDrop(info: DropInfo) -> Bool {
        guard let item = info.itemProviders(for: [.text]).first else { return false }
        item.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String else { return }
            let uuidStr = raw.hasPrefix("snip:") ? String(raw.dropFirst("snip:".count)) : raw
            guard let sourceID = UUID(uuidString: uuidStr) else { return }
            DispatchQueue.main.async {
                guard let from = allSnippets.firstIndex(where: { $0.id == sourceID }),
                      let to = allSnippets.firstIndex(where: { $0.id == targetID }) else { return }
                move(from, to)
            }
        }
        return true
    }
}

struct SnippetEditor: View {
    enum Mode { case create, edit(Snippet) }

    let mode: Mode
    let onSave: (Snippet) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var id: UUID
    @State private var name: String
    @State private var command: String

    init(mode: Mode, onSave: @escaping (Snippet) -> Void) {
        self.mode = mode
        self.onSave = onSave
        switch mode {
        case .create:
            _id = State(initialValue: UUID())
            _name = State(initialValue: "")
            _command = State(initialValue: "")
        case .edit(let s):
            _id = State(initialValue: s.id)
            _name = State(initialValue: s.name)
            _command = State(initialValue: s.command)
        }
    }

    private var title: String {
        if case .edit = mode { return "Edit Snippet" }
        return "New Snippet"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3).bold()
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. Tail nginx log"))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Command").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $command)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minWidth: 420, minHeight: 120)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                        )
                    Text("Multi-line = multiple commands. Sent with a trailing newline when you double-click / click ✈.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let final = trimmedName.isEmpty
                        ? String(command.prefix(30)).trimmingCharacters(in: .whitespacesAndNewlines)
                        : trimmedName
                    onSave(Snippet(id: id, name: final.isEmpty ? "Untitled" : final, command: command))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 460)
    }
}
