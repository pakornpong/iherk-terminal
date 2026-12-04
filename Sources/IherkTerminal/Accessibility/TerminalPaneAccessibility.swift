import AppKit
import Carbon.HIToolbox
import Darwin
import SwiftTerm

/// Identity and state of one pane, pushed down to its terminal view by
/// `SessionController` whenever either changes. A pane with no descriptor —
/// which is every pane until it is wired up — is not exposed at all.
struct PaneAccessibilityDescriptor: Equatable {
    var sessionID: UUID
    var isLocalShell: Bool
    var paneTitle: String
    var isConnected: Bool
    var isOptedIn: Bool
}

/// `TerminalScreenSource` over a live SwiftTerm emulator.
///
/// `Terminal.getLine(row:)` is already relative to the top *visible* row, so
/// rows above the fold are unreachable from here by construction — which is
/// exactly the guarantee the accessibility surface needs about scrollback.
struct LiveTerminalScreen: TerminalScreenSource {
    let terminal: Terminal

    var visibleRowCount: Int { terminal.rows }

    func visibleRow(_ index: Int) -> String? {
        guard index >= 0, index < terminal.rows,
              let line = terminal.getLine(row: index) else { return nil }
        return line.translateToString(trimRight: true)
    }

    /// SwiftTerm reports the cursor relative to the buffer's base row, which
    /// equals the top visible row unless the user has scrolled back. Scrolled
    /// back, the cursor is usually off screen anyway and the caret attributes
    /// are informational only — text insertion goes to the pty, where the
    /// shell's own cursor decides where characters land.
    var cursorPosition: (column: Int, row: Int)? {
        let location = terminal.getCursorLocation()
        guard location.y >= 0, location.y < terminal.rows else { return nil }
        return (column: location.x, row: location.y)
    }
}

extension DropAwareTerminalView {

    /// Live view of the pane's state. Recomputed on every accessibility call:
    /// a revoked grant, a password prompt or a dead shell has to take effect
    /// on the very next read, not on the next time something pushes an update.
    func paneAccessibilityContext() -> PaneAccessibilityContext {
        if let override = accessibilityContextOverride { return override }
        guard let descriptor = accessibilityDescriptor else { return PaneAccessibilityContext() }

        let flags = SecureInputPolicy.localFlags(forMaster: process.childfd)
        return PaneAccessibilityContext(
            isLocalShell: descriptor.isLocalShell,
            isOptedIn: descriptor.isOptedIn,
            isConnected: descriptor.isConnected && flags != nil,
            isCredentialPrompt: flags.map(SecureInputPolicy.isCredentialPrompt) ?? false,
            isSecureEventInputEnabled: IsSecureEventInputEnabled(),
            isAlternateScreen: getTerminal().isCurrentBufferAlternate
        )
    }

    var isPaneAccessibilityExposed: Bool {
        PaneAccessibilityGate.isReadable(paneAccessibilityContext())
    }

    /// Visible screen, trimmed. Empty when the pane is not exposed — callers
    /// are expected to have checked, this is the belt to that braces.
    func paneAccessibilityLines() -> [String] {
        guard isPaneAccessibilityExposed else { return [] }
        return AccessibilityScreenText.lines(from: LiveTerminalScreen(terminal: getTerminal()))
    }

    /// Put draft text at the prompt. Returns false — and types nothing — when
    /// the pane is shut, when the text could submit a command, or when it is
    /// too long. Nothing here can execute anything: the sanitizer guarantees
    /// no newline reaches the pty, so the line sits at the prompt until the
    /// user presses Return.
    @discardableResult
    func insertPaneAccessibilityDraft(_ raw: String) -> Bool {
        let context = paneAccessibilityContext()
        if let denial = PaneAccessibilityGate.denialForDraftInsert(context) {
            NSLog("iherk[a11y]: draft refused (\(denial.rawValue))")
            return false
        }
        switch AccessibilityDraftText.sanitize(raw) {
        case .failure(let rejection):
            NSLog("iherk[a11y]: draft refused (\(rejection.rawValue))")
            return false
        case .success(let text):
            if let insert = accessibilityDraftInsert {
                insert(text)
            } else {
                send(txt: text)
            }
            NSLog("iherk[a11y]: inserted \(text.count) draft characters")
            return true
        }
    }
}
