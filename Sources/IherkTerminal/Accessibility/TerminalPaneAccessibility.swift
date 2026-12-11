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

/// `TerminalScreenSource` over a copy of the pane's visible screen.
///
/// SwiftTerm hands out a `TerminalContentSnapshot` rather than the live
/// emulator, and the `.viewport` region is exactly the rows on screen — so
/// rows above the fold are unreachable from here by construction, which is
/// the guarantee the accessibility surface needs about scrollback. Cells in a
/// snapshot carry their whole text, so a grapheme cluster such as a Thai
/// consonant with its vowel sign survives the read intact.
struct LiveTerminalScreen: TerminalScreenSource {
    let snapshot: TerminalContentSnapshot

    var visibleRowCount: Int { snapshot.rows.count }

    func visibleRow(_ index: Int) -> String? {
        guard index >= 0, index < snapshot.rows.count else { return nil }
        return snapshot.rows[index].text
    }

    /// The snapshot numbers rows so they survive scrolling; the surface wants
    /// an index into the visible rows, so the top row's number is the origin.
    /// Nil once the cursor sits outside the rows that were copied.
    var cursorPosition: (column: Int, row: Int)? {
        guard let top = snapshot.rows.first?.absoluteRow else { return nil }
        let row = snapshot.cursorRow - top
        guard row >= 0, row < snapshot.rows.count else { return nil }
        return (column: snapshot.cursorColumn, row: row)
    }
}

/// What a pane with no terminal session behind it reads as.
struct EmptyTerminalScreen: TerminalScreenSource {
    var visibleRowCount: Int { 0 }
    func visibleRow(_ index: Int) -> String? { nil }
    var cursorPosition: (column: Int, row: Int)? { nil }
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
            isAlternateScreen: terminalInputStateSnapshot()?.isAlternateBuffer ?? false
        )
    }

    /// A copy of the visible screen. Empty when no session is attached, so
    /// every reader below sees an empty pane rather than stale rows.
    func paneAccessibilityScreen() -> TerminalScreenSource {
        guard let snapshot = terminalContentSnapshot(region: .viewport) else {
            return EmptyTerminalScreen()
        }
        return LiveTerminalScreen(snapshot: snapshot)
    }

    var isPaneAccessibilityExposed: Bool {
        PaneAccessibilityGate.isReadable(paneAccessibilityContext())
    }

    /// Visible screen, trimmed. Empty when the pane is not exposed — callers
    /// are expected to have checked, this is the belt to that braces.
    func paneAccessibilityLines() -> [String] {
        guard isPaneAccessibilityExposed else { return [] }
        return AccessibilityScreenText.lines(from: paneAccessibilityScreen())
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
