import SwiftUI
import AppKit

struct PaneView: View {
    let tabID: UUID
    let pane: Pane
    let focusedSessionID: UUID
    @EnvironmentObject var sessions: SessionStore

    var body: some View {
        switch pane {
        case .leaf(let sid):
            LeafPaneView(
                tabID: tabID,
                sessionID: sid,
                isFocused: sid == focusedSessionID
            )
            .id(sid)

        case .split(let splitID, let axis, let first, let second, let ratio):
            SplitContainer(
                axis: axis,
                ratio: ratio,
                onRatioChanged: { r in
                    sessions.updateSplitRatio(inTab: tabID, splitID: splitID, ratio: r)
                },
                first: {
                    PaneView(tabID: tabID, pane: first, focusedSessionID: focusedSessionID)
                },
                second: {
                    PaneView(tabID: tabID, pane: second, focusedSessionID: focusedSessionID)
                }
            )
        }
    }
}

private enum DropQuadrant: Equatable {
    case left, right, top, bottom

    static func from(location: CGPoint, in size: CGSize) -> DropQuadrant {
        let x = location.x, y = location.y
        let w = size.width, h = size.height
        let dL = x, dR = w - x, dT = y, dB = h - y
        let minD = min(dL, dR, dT, dB)
        if minD == dL { return .left }
        if minD == dR { return .right }
        if minD == dT { return .top }
        return .bottom
    }

    var axis: PaneAxis {
        switch self {
        case .left, .right: return .horizontal
        case .top, .bottom: return .vertical
        }
    }

    var newOnFirstSide: Bool {
        switch self {
        case .left, .top: return true
        case .right, .bottom: return false
        }
    }
}

private struct LeafPaneView: View {
    let tabID: UUID
    let sessionID: UUID
    let isFocused: Bool
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var connections: ConnectionStore
    @EnvironmentObject var accessibility: AccessibilityStore

    @State private var isTargeted = false
    @State private var hoverQuadrant: DropQuadrant?
    @State private var editingStartupCommand = false

    var body: some View {
        ZStack {
            terminalContent
            if isTargeted, let q = hoverQuadrant {
                GeometryReader { geo in
                    dropOverlay(for: q, in: geo.size)
                        .allowsHitTesting(false)
                }
            }
        }
        .onAppear {
            installPaneCallbacks()
            syncAccessibility()
        }
        .onChange(of: isFocused) { _, focused in
            if focused { takeKeyboardFocus() }
        }
        .onChange(of: accessibility.grants) { _, _ in syncAccessibility() }
        .onChange(of: currentConnection) { _, _ in syncAccessibility() }
        .sheet(isPresented: $editingStartupCommand) {
            StartupCommandEditor(
                initial: sessions.tab(id: tabID)?.paneStartupOverrides[sessionID]
                    ?? currentConnection?.startupCommand
                    ?? "",
                onSave: { newCommand in
                    sessions.setStartupCommandOverride(
                        inTab: tabID,
                        sessionID: sessionID,
                        override: newCommand
                    )
                }
            )
        }
    }

    /// Put the keyboard on this pane now that the app calls it focused, so a
    /// header click moves where typing goes as well as the border. Only ever
    /// takes first responder off another pane — a sheet, the find bar or any
    /// other control keeps it.
    private func takeKeyboardFocus() {
        guard let view = sessions.controller(for: sessionID)?.terminalView,
              let window = view.window,
              window.firstResponder !== view else { return }
        let holder = window.firstResponder
        guard holder == nil || holder is DropAwareTerminalView || holder === window else { return }
        window.makeFirstResponder(view)
    }

    private var currentConnection: Connection? {
        connections.connections.first { c in
            sessions.controller(for: sessionID)?.connectionID == c.id
        }
    }

    /// Whether this pane answers accessibility clients. Only ever true for a
    /// local shell the user turned on by hand.
    private var isAccessibilityEnabled: Bool {
        currentConnection?.kind == .local && accessibility.isEnabled(sessionID)
    }

    /// Push the pane's identity and its grant down to the terminal view. The
    /// view is rebuilt on every connect, so this runs on appear and whenever
    /// the grant or the connection behind the pane changes.
    private func syncAccessibility() {
        guard let controller = sessions.controller(for: sessionID),
              let connection = currentConnection else { return }
        controller.configureAccessibility(
            connection: connection,
            optedIn: accessibility.isEnabled(sessionID)
        )
    }

    private func setAccessibilityEnabled(_ enabled: Bool) {
        // Guarded here as well as in the gate: an SSH pane must not even be
        // able to hold a grant, so a connection swapped under the pane cannot
        // inherit one.
        guard let connection = currentConnection, connection.kind == .local else { return }
        accessibility.setEnabled(enabled, for: sessionID, label: connection.name)
        syncAccessibility()
    }

    private func installPaneCallbacks() {
        guard let controller = sessions.controller(for: sessionID) else {
            NSLog("iherk[leaf]: installPaneCallbacks: no controller for \(sessionID)")
            return
        }
        NSLog("iherk[leaf]: installing pane callbacks for \(sessionID)")
        // A click in the terminal body is swallowed by the AppKit view, so the
        // tap gestures below never see it. The view reports it instead.
        controller.onPaneFocusRequested = {
            sessions.focusPane(inTab: tabID, sessionID: sessionID)
        }
        controller.onPaneDrop = { payload, point, size in
            NSLog("iherk[leaf]: onPaneDrop payload=\(payload)")
            let q = DropQuadrant.from(location: point, in: size)
            isTargeted = false
            hoverQuadrant = nil
            handleDrop(payload: payload, quadrant: q)
        }
        controller.onPaneDragHover = { point, size in
            if let point {
                isTargeted = true
                hoverQuadrant = DropQuadrant.from(location: point, in: size)
            } else {
                isTargeted = false
                hoverQuadrant = nil
            }
        }
    }

    private var terminalContent: some View {
        VStack(spacing: 0) {
            paneHeader
            Group {
                if let controller = sessions.controller(for: sessionID) {
                    TerminalHost(controller: controller)
                } else {
                    Color.black
                }
            }
            .padding(8)
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isFocused
                        ? Color.accentColor.opacity(0.55)
                        : Color.white.opacity(0.08),
                    lineWidth: isFocused ? 1.5 : 1
                )
        )
        .padding(3)
        .contentShape(Rectangle())
        .onTapGesture {
            sessions.focusPane(inTab: tabID, sessionID: sessionID)
        }
    }

    private var connectionName: String {
        connections.connections.first { c in
            sessions.controller(for: sessionID)?.connectionID == c.id
        }?.name ?? "Pane"
    }

    private var paneHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(connectionName)
                .font(.system(size: 11, weight: isFocused ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(isFocused ? Color.primary : Color.secondary)
            if isAccessibilityEnabled {
                // Always visible while the grant is live, so the pane can
                // never be readable by automation without the user seeing it.
                Image(systemName: "figure.wave.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tint)
                    .help("Accessibility access is on for this pane — clients can read the visible text and put draft text at the prompt.")
            }
            Spacer(minLength: 4)
            CloseButton {
                sessions.closePane(inTab: tabID, sessionID: sessionID)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(height: 26)
        .background(headerBackground)
        .overlay(
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1),
            alignment: .bottom
        )
        .contentShape(Rectangle())
        .onTapGesture {
            sessions.focusPane(inTab: tabID, sessionID: sessionID)
        }
        .onDrag {
            NSItemProvider(object: "pane:\(sessionID.uuidString)" as NSString)
        }
        .contextMenu {
            Button("Set Startup Command…") { editingStartupCommand = true }
            if currentConnection?.kind == .local {
                Divider()
                Toggle(
                    "Allow Accessibility Access",
                    isOn: Binding(
                        get: { accessibility.isEnabled(sessionID) },
                        set: { setAccessibilityEnabled($0) }
                    )
                )
            }
            Divider()
            Button("Close Pane", role: .destructive) {
                sessions.closePane(inTab: tabID, sessionID: sessionID)
            }
        }
        .help("Drag to move this pane")
    }

    @ViewBuilder
    private var headerBackground: some View {
        if isFocused {
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.22),
                    Color.accentColor.opacity(0.10)
                ],
                startPoint: .top, endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.06),
                    Color.white.opacity(0.02)
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private func dropOverlay(for q: DropQuadrant, in size: CGSize) -> some View {
        let color = Color.accentColor.opacity(0.28)
        let border = Color.accentColor
        return ZStack {
            switch q {
            case .left:
                HStack(spacing: 0) {
                    Rectangle().fill(color).frame(width: size.width / 2)
                    Spacer(minLength: 0)
                }
            case .right:
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle().fill(color).frame(width: size.width / 2)
                }
            case .top:
                VStack(spacing: 0) {
                    Rectangle().fill(color).frame(height: size.height / 2)
                    Spacer(minLength: 0)
                }
            case .bottom:
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle().fill(color).frame(height: size.height / 2)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(border, lineWidth: 2)
        )
    }

    private func handleDrop(payload: String, quadrant: DropQuadrant) {
        NSLog("iherk[leaf]: handleDrop payload=\(payload) quadrant=\(quadrant)")

        // "pane:<uuid>" → move an existing pane, don't open a new session.
        if payload.hasPrefix("pane:") {
            let uuidStr = String(payload.dropFirst("pane:".count))
            guard let sourceID = UUID(uuidString: uuidStr) else { return }
            guard sourceID != sessionID else { return }
            sessions.movePane(
                sourceSessionID: sourceID,
                targetSessionID: sessionID,
                axis: quadrant.axis,
                newOnFirstSide: quadrant.newOnFirstSide
            )
            return
        }

        // Otherwise open a new session: "conn:<uuid>", "tab:<uuid>", or bare "<uuid>".
        let uuidStr: String
        if payload.hasPrefix("conn:") {
            uuidStr = String(payload.dropFirst("conn:".count))
        } else if payload.hasPrefix("tab:") {
            uuidStr = String(payload.dropFirst("tab:".count))
        } else {
            uuidStr = payload
        }

        guard let uuid = UUID(uuidString: uuidStr) else {
            NSLog("iherk[leaf]: aborting — bad uuid \(uuidStr)")
            return
        }

        var connection = connections.connections.first { $0.id == uuid }
        if connection == nil, let tab = sessions.tab(id: uuid) {
            connection = connections.connections.first { $0.id == tab.connectionID }
        }
        guard let connection else {
            NSLog("iherk[leaf]: aborting — could not resolve uuid=\(uuid) to a connection")
            return
        }

        sessions.splitPane(
            inTab: tabID,
            targetSessionID: sessionID,
            axis: quadrant.axis,
            connection: connection,
            newPaneOnFirstSide: quadrant.newOnFirstSide
        )
    }
}

private struct StartupCommandEditor: View {
    let initial: String
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Startup Command").font(.title3).bold()
            Text("Sent to the shell after this pane connects (or reconnects). Blank clears the override and falls back to the connection's default.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .frame(minWidth: 420, minHeight: 140)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                )
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    onSave(text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 460)
        .onAppear { text = initial }
    }
}

private struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 14, height: 14)
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .background(
                    Circle()
                        .fill(hovering ? Color.white.opacity(0.15) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Close pane")
    }
}

private struct SplitContainer<F: View, S: View>: View {
    let axis: PaneAxis
    let ratio: Double
    let onRatioChanged: (Double) -> Void
    @ViewBuilder let first: () -> F
    @ViewBuilder let second: () -> S

    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let total = axis == .horizontal ? geo.size.width : geo.size.height
            let dividerThickness: CGFloat = 4
            let minSize: CGFloat = 80
            let ideal = total * CGFloat(ratio) - dividerThickness / 2
            let firstSize = max(minSize, min(total - minSize - dividerThickness, ideal))

            switch axis {
            case .horizontal:
                HStack(spacing: 0) {
                    first().frame(width: firstSize)
                    divider(vertical: true, total: total)
                    second().frame(minWidth: 0, maxWidth: .infinity)
                }
            case .vertical:
                VStack(spacing: 0) {
                    first().frame(height: firstSize)
                    divider(vertical: false, total: total)
                    second().frame(minHeight: 0, maxHeight: .infinity)
                }
            }
        }
    }

    private func divider(vertical: Bool, total: CGFloat) -> some View {
        // Nearly invisible: the gap between the rounded pane cards already
        // reads as a separator; this handle is just for grabbing to resize.
        Color.clear
            .frame(width: vertical ? 4 : nil, height: vertical ? nil : 4)
            .contentShape(Rectangle().inset(by: -4))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if dragStart == nil { dragStart = ratio }
                        let delta = vertical ? g.translation.width : g.translation.height
                        let start = dragStart ?? ratio
                        let newRatio = max(0.1, min(0.9, start + Double(delta) / Double(total)))
                        onRatioChanged(newRatio)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onHover { inside in
                if inside {
                    (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
    }
}
