import SwiftUI
import AppKit
import SwiftTerm

@MainActor
final class SessionController: NSObject, ObservableObject, LocalProcessTerminalViewDelegate, Identifiable {
    enum Status: Equatable {
        case idle
        case connecting
        case connected
        case exited(Int32?)
    }

    let id: UUID
    let connectionID: UUID
    let openedAt: Date = Date()

    @Published private(set) var status: Status = .idle
    @Published private(set) var sessionID: UUID = UUID()
    private(set) var terminalView: DropAwareTerminalView

    /// pid of the shell behind the current pty, or 0 when nothing is running,
    /// and the device number of that pty. Both are kept separately from
    /// `terminalView.process` so teardown still knows what to kill after the
    /// process object (and its master fd) have been torn down.
    private var shellPID: pid_t = 0
    private var shellTTY: dev_t = -1

    /// If set, this command is sent to the shell after connect instead of the
    /// connection's `startupCommand`. `nil` means fall back to the connection.
    var overrideStartupCommand: String?

    /// Called when a payload is dropped on this session's terminal.
    /// Signature: `(payload, dropPointInView, viewSize)`.
    var onPaneDrop: ((String, CGPoint, CGSize) -> Void)?

    /// Called continuously during drag hover; nil point means drag left.
    /// Signature: `(hoverPointOrNil, viewSize)`.
    var onPaneDragHover: ((CGPoint?, CGSize) -> Void)?

    /// Called when the user clicks this session's terminal. The pane uses it
    /// to make itself the app's focused pane.
    var onPaneFocusRequested: (() -> Void)?

    /// Whether the user has turned the accessibility surface on for this pane.
    /// Off until they do, and only ever consulted for local shells — see
    /// `PaneAccessibility`.
    private var accessibilityOptIn = false
    private var isLocalShell = false
    private var paneTitle = ""

    init(id: UUID = UUID(), connectionID: UUID) {
        self.id = id
        self.connectionID = connectionID
        self.terminalView = DropAwareTerminalView(frame: .zero)
        super.init()
        self.terminalView.processDelegate = self
        hookTerminalCallbacks()
    }

    /// Build the (executable, args) pair to spawn for a given connection.
    /// SSH connections shell out to `/usr/bin/ssh`; local connections invoke
    /// the user's `$SHELL` (falling back to `/bin/zsh`).
    static func command(for c: Connection) -> (String, [String]) {
        switch c.kind {
        case .ssh:
            var args: [String] = ["-p", String(c.port)]
            let identity = (c.identityFile as NSString).expandingTildeInPath
            if !c.identityFile.isEmpty {
                args.append(contentsOf: ["-i", identity])
            }
            let extras = c.extraArgs.trimmingCharacters(in: .whitespaces)
            if !extras.isEmpty {
                args.append(contentsOf: extras.split(whereSeparator: \.isWhitespace).map(String.init))
            }
            args.append("\(c.username)@\(c.host)")
            return ("/usr/bin/ssh", args)

        case .local:
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            let extras = c.extraArgs.trimmingCharacters(in: .whitespaces)
            let args: [String] = extras.isEmpty
                ? ["-il"]
                : extras.split(whereSeparator: \.isWhitespace).map(String.init)
            return (shell, args)
        }
    }

    private func hookTerminalCallbacks() {
        terminalView.onDropPayload = { [weak self] payload, point, size in
            let cg = CGPoint(x: point.x, y: point.y)
            let sz = CGSize(width: size.width, height: size.height)
            NSLog("iherk[ctrl]: got drop payload=\(payload) onPaneDrop=\(self?.onPaneDrop != nil ? "SET" : "NIL")")
            Task { @MainActor in self?.onPaneDrop?(payload, cg, sz) }
        }
        terminalView.onDropFiles = { [weak self] urls in
            Task { @MainActor in self?.insertFilePaths(urls) }
        }
        terminalView.onFocusRequested = { [weak self] in
            Task { @MainActor in self?.onPaneFocusRequested?() }
        }
        terminalView.onDragHover = { [weak self] point, size in
            let cg = point.map { CGPoint(x: $0.x, y: $0.y) }
            let sz = CGSize(width: size.width, height: size.height)
            Task { @MainActor in self?.onPaneDragHover?(cg, sz) }
        }
        // Draft text from the accessibility surface takes the same path as a
        // dropped file path: typed at the prompt, never submitted. Routing it
        // through the controller means the session's own view of "connected"
        // has the last word.
        terminalView.accessibilityDraftInsert = { [weak self] text in
            Task { @MainActor in
                guard let self, self.status == .connected else { return }
                self.terminalView.process.send(data: Array(text.utf8)[...])
            }
        }
        pushAccessibilityDescriptor()
    }

    // MARK: Accessibility

    /// Re-state who this pane is and whether the user has opted it in. Called
    /// whenever either could have changed — the view is rebuilt on every
    /// connect, so the descriptor has to be pushed again each time.
    func configureAccessibility(connection: Connection, optedIn: Bool) {
        isLocalShell = connection.kind == .local
        paneTitle = connection.name
        accessibilityOptIn = optedIn
        pushAccessibilityDescriptor()
    }

    private func pushAccessibilityDescriptor() {
        terminalView.accessibilityDescriptor = PaneAccessibilityDescriptor(
            sessionID: id,
            isLocalShell: isLocalShell,
            paneTitle: paneTitle,
            isConnected: status == .connected,
            isOptedIn: accessibilityOptIn
        )
    }

    /// Type the dropped files' paths at the shell prompt (shell-quoted,
    /// space separated, with a trailing space) — same behaviour as
    /// Terminal.app and iTerm2. Nothing is executed; the user still hits
    /// Return themselves.
    private func insertFilePaths(_ urls: [URL]) {
        guard status == .connected else { return }
        let text = urls.map { Self.shellQuote($0.path) }.joined(separator: " ") + " "
        let bytes = Array(text.utf8)
        terminalView.process.send(data: bytes[...])
    }

    /// Wrap a path in single quotes unless it is made purely of characters no
    /// shell treats specially. Embedded single quotes are closed, escaped and
    /// reopened (`it's` -> `'it'\''s'`).
    static func shellQuote(_ path: String) -> String {
        let safe = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-+/@:,=")
        if !path.isEmpty, path.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func connect(_ c: Connection) {
        switch status {
        case .connecting, .connected: return
        default: break
        }

        // Fresh view per session — sidesteps LocalProcess reuse edge cases.
        let fresh = DropAwareTerminalView(frame: .zero)
        fresh.processDelegate = self
        terminalView = fresh
        hookTerminalCallbacks()
        sessionID = UUID()

        let (executable, args) = SessionController.command(for: c)

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["LC_ALL"] = env["LC_ALL"] ?? "en_US.UTF-8"
        let envArray = env.map { "\($0.key)=\($0.value)" }

        status = .connecting
        fresh.startProcess(
            executable: executable,
            args: args,
            environment: envArray,
            currentDirectory: c.kind == .local ? NSHomeDirectory() : nil
        )
        // forkpty has already run by the time startProcess returns, so the pid
        // is available immediately. Register it so quitting the app can still
        // tear this session down even if its tab was never closed.
        shellPID = fresh.process.shellPid
        shellTTY = ProcessReaper.ttyDevice(forMaster: fresh.process.childfd)
        ProcessReaper.register(pid: shellPID, ttyDev: shellTTY)
        status = .connected
        pushAccessibilityDescriptor()

        // Send startup command after a small delay so ssh has time to
        // authenticate and open the shell. Runs on the main queue; if the
        // controller is torn down before firing, [weak self] skips it.
        let command = (overrideStartupCommand ?? c.startupCommand)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !command.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.status == .connected else { return }
                let payload = command + "\n"
                let bytes = Array(payload.utf8)
                self.terminalView.process.send(data: bytes[...])
            }
        }
    }

    func disconnect() {
        guard status == .connecting || status == .connected else { return }
        let (pid, tty) = (shellPID, shellTTY)
        shellPID = 0
        shellTTY = -1
        // Take the process tree down before tearing the pty down.
        // LocalProcess.terminate() only sends SIGTERM to the shell itself,
        // which an interactive zsh ignores, and never touches the jobs the
        // shell started — they sit in their own process groups and used to
        // survive the tab, still holding their ports.
        if pid > 0 { ProcessReaper.reap(root: pid, ttyDev: tty) }
        terminalView.terminate()
        // LocalProcess.terminate() cancels its own DispatchSource childMonitor,
        // so the delegate `processTerminated` never fires for a user-initiated
        // disconnect. Transition explicitly.
        status = .exited(nil)
        pushAccessibilityDescriptor()
    }

    // MARK: LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        Task { @MainActor in source.window?.title = title }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            // The shell exited on its own (`exit`, Ctrl-D, a crash). Its jobs
            // may outlive it, so sweep the tree here too, not just on close.
            let (pid, tty) = (self.shellPID, self.shellTTY)
            self.shellPID = 0
            self.shellTTY = -1
            if pid > 0 { ProcessReaper.reap(root: pid, ttyDev: tty) }
            self.status = .exited(exitCode)
            self.pushAccessibilityDescriptor()
        }
    }
}

struct TerminalHost: View {
    @ObservedObject var controller: SessionController
    @EnvironmentObject var connections: ConnectionStore

    private var connection: Connection? {
        connections.connections.first { $0.id == controller.connectionID }
    }

    var body: some View {
        ZStack {
            TerminalRepresentable(view: controller.terminalView)
                .id(controller.sessionID)
                .background(Color.black)

            switch controller.status {
            case .idle:
                overlay(icon: "terminal", title: "Not Connected") {
                    if let c = connection {
                        Button {
                            controller.connect(c)
                        } label: {
                            Label("Connect", systemImage: "play.fill")
                                .padding(.horizontal, 8)
                        }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                    }
                }
            case .connecting:
                overlay(icon: "network", title: "Connecting…") {
                    ProgressView().controlSize(.small)
                }
            case .exited(let code):
                overlay(icon: "xmark.circle", title: "Disconnected") {
                    if let code, code != 0 {
                        Text("Exit code: \(code)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let c = connection {
                        Button {
                            controller.connect(c)
                        } label: {
                            Label("Reconnect", systemImage: "arrow.clockwise")
                                .padding(.horizontal, 8)
                        }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                    }
                }
            case .connected:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func overlay<C: View>(
        icon: String,
        title: String,
        @ViewBuilder content: () -> C
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text(title).font(.title3).bold()
            if let c = connection {
                Text("\(c.username)@\(c.host):\(c.port)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }
}

private struct TerminalRepresentable: NSViewRepresentable {
    let view: LocalProcessTerminalView
    func makeNSView(context: Context) -> LocalProcessTerminalView { view }
    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {}
}
