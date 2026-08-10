import SwiftUI
import AppKit

struct ConnectionEditor: View {
    enum Mode {
        case create
        case createLocal
        case edit(Connection)
    }

    let mode: Mode
    var onSave: (Connection) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var id: UUID
    @State private var kind: ConnectionKind
    @State private var name: String
    @State private var host: String
    @State private var port: String
    @State private var username: String
    @State private var identityFile: String
    @State private var extraArgs: String
    @State private var startupCommand: String

    init(mode: Mode, onSave: @escaping (Connection) -> Void) {
        self.mode = mode
        self.onSave = onSave
        switch mode {
        case .create:
            _id = State(initialValue: UUID())
            _kind = State(initialValue: .ssh)
            _name = State(initialValue: "")
            _host = State(initialValue: "")
            _port = State(initialValue: "22")
            _username = State(initialValue: NSUserName())
            _identityFile = State(initialValue: "")
            _extraArgs = State(initialValue: "")
            _startupCommand = State(initialValue: "")
        case .createLocal:
            _id = State(initialValue: UUID())
            _kind = State(initialValue: .local)
            _name = State(initialValue: "Local Shell")
            _host = State(initialValue: "")
            _port = State(initialValue: "22")
            _username = State(initialValue: NSUserName())
            _identityFile = State(initialValue: "")
            _extraArgs = State(initialValue: "")
            _startupCommand = State(initialValue: "")
        case .edit(let c):
            _id = State(initialValue: c.id)
            _kind = State(initialValue: c.kind)
            _name = State(initialValue: c.name)
            _host = State(initialValue: c.host)
            _port = State(initialValue: String(c.port))
            _username = State(initialValue: c.username)
            _identityFile = State(initialValue: c.identityFile)
            _extraArgs = State(initialValue: c.extraArgs)
            _startupCommand = State(initialValue: c.startupCommand)
        }
    }

    private var title: String {
        switch mode {
        case .edit: return "Edit Connection"
        case .createLocal: return "New Local Terminal"
        case .create: return "New Connection"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2).bold()
            Form {
                Picker("Type", selection: $kind) {
                    ForEach(ConnectionKind.allCases) { k in
                        Text(k.label).tag(k)
                    }
                }
                TextField("Name", text: $name, prompt: Text("Optional label"))
                if kind == .ssh {
                    TextField("Host", text: $host, prompt: Text("example.com"))
                    TextField("Port", text: $port)
                    TextField("Username", text: $username)
                    HStack {
                        TextField("Identity file (optional)", text: $identityFile,
                                  prompt: Text("Leave empty to use agent / ~/.ssh/config"))
                        Button("Browse…", action: pickKey)
                    }
                    TextField("Extra ssh args", text: $extraArgs,
                              prompt: Text("e.g. -A -L 8080:localhost:80"))
                } else {
                    TextField("Shell args", text: $extraArgs,
                              prompt: Text("Default: -il (interactive login shell)"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Startup command").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $startupCommand)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 60, maxHeight: 100)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                        )
                    Text("Runs in the shell 1.5s after connect. Multi-line = multiple commands.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var isValid: Bool {
        switch kind {
        case .ssh:   return !host.isEmpty && !username.isEmpty
        case .local: return !name.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func save() {
        let finalName: String = {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
            return kind == .ssh ? "\(username)@\(host)" : "Local Shell"
        }()
        let c = Connection(
            id: id,
            name: finalName,
            host: host,
            port: Int(port) ?? 22,
            username: username,
            identityFile: identityFile,
            extraArgs: extraArgs,
            startupCommand: startupCommand,
            kind: kind
        )
        onSave(c)
        dismiss()
    }

    private func pickKey() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let sshDir = (NSString(string: "~/.ssh") as NSString).expandingTildeInPath
        panel.directoryURL = URL(fileURLWithPath: sshDir)
        if panel.runModal() == .OK, let url = panel.url {
            identityFile = url.path
        }
    }
}
