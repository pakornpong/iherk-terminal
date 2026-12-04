import Foundation
import Darwin

/// Vendor-neutral accessibility surface for terminal panes.
///
/// The app exposes nothing special to automation by default. When — and only
/// when — the user turns it on for one specific **local shell** pane, that
/// pane starts answering the standard macOS accessibility attributes any
/// client already knows how to use (`AXRole`, `AXIdentifier`, `AXValue`,
/// `AXSelectedText`). There is no socket, no RPC, no client allow-list and no
/// vendor SDK: whatever the user has already granted Accessibility to — Dot,
/// Claude, Antigravity, VoiceOver, a one-off AppleScript — sees the same thing.
///
/// What is deliberately *not* reachable this way:
///
///   * SSH panes — only `ConnectionKind.local` panes can ever be exposed;
///   * scrollback that is not on screen — reads go through the visible grid;
///   * credentials — a `getpass(3)`-style prompt (canonical input with echo
///     off) and system-wide secure event input both shut the surface off;
///   * saved snippets and connection records — they are not part of this
///     surface at all;
///   * command execution — see `AccessibilityDraftText`, which refuses every
///     character that could submit a line.
enum PaneAccessibility {
    /// Prefix of the `AXIdentifier` every exposed pane carries. Clients can
    /// find panes by matching this without knowing anything else about us.
    static let identifierPrefix = "com.iherk.terminal.local-pane"

    /// `AXIdentifier` for a pane: `<prefix>.<session uuid>`. Stable for the
    /// life of the pane, including across app relaunches, because pane
    /// session ids are themselves persisted in `layout.json`.
    static func identifier(for sessionID: UUID) -> String {
        "\(identifierPrefix).\(sessionID.uuidString)"
    }

    /// Inverse of `identifier(for:)`; nil for anything that is not ours.
    static func sessionID(fromIdentifier identifier: String) -> UUID? {
        let prefix = identifierPrefix + "."
        guard identifier.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(prefix.count)))
    }

    /// `AXRoleDescription`. The role itself stays the standard `AXTextArea`
    /// so clients that only understand stock roles still work.
    static let roleDescription = "local shell terminal pane"

    /// `AXHelp`. Spells out the contract, since the insert-without-submit
    /// behaviour is the one thing a client cannot guess from the role.
    static let helpText = """
        Local shell pane. AXValue is the text currently visible on screen \
        (scrollback that is off screen is not exposed). To put draft text at \
        the prompt, set AXSelectedText; the text is inserted where the cursor \
        is and is never submitted — no newline is sent, and any control \
        character in the request makes it fail. The user presses Return \
        themselves. This pane answers only because the user turned \
        accessibility access on for it.
        """
}

/// Everything about one pane that the gate below needs. Gathered fresh on
/// every accessibility call: nothing here is cached, so revoking access or
/// hitting a password prompt takes effect immediately.
struct PaneAccessibilityContext: Equatable {
    /// `ConnectionKind.local`. SSH panes are never exposed.
    var isLocalShell: Bool
    /// The user turned access on for this specific pane.
    var isOptedIn: Bool
    /// A shell is actually running behind the pty.
    var isConnected: Bool
    /// The pty is in `getpass(3)` mode — a password or passphrase is being typed.
    var isCredentialPrompt: Bool
    /// macOS secure event input is on somewhere on the system.
    var isSecureEventInputEnabled: Bool
    /// The emulator is on the alternate screen — a full-screen program (vim,
    /// less, htop) owns the keyboard, so typed characters are its commands.
    var isAlternateScreen: Bool

    init(
        isLocalShell: Bool = false,
        isOptedIn: Bool = false,
        isConnected: Bool = false,
        isCredentialPrompt: Bool = false,
        isSecureEventInputEnabled: Bool = false,
        isAlternateScreen: Bool = false
    ) {
        self.isLocalShell = isLocalShell
        self.isOptedIn = isOptedIn
        self.isConnected = isConnected
        self.isCredentialPrompt = isCredentialPrompt
        self.isSecureEventInputEnabled = isSecureEventInputEnabled
        self.isAlternateScreen = isAlternateScreen
    }
}

/// Why a pane refused an accessibility request. Surfaced in logs and in the
/// Settings pane so a user can tell "off" from "temporarily shut".
enum PaneAccessibilityDenial: String, Equatable {
    case notLocalShell
    case notOptedIn
    case notConnected
    case credentialPrompt
    case secureEventInput
    case alternateScreen
}

enum PaneAccessibilityGate {
    /// Reading the visible screen. Ordered most-permanent reason first so the
    /// denial a client sees is the most useful one.
    static func denialForRead(_ c: PaneAccessibilityContext) -> PaneAccessibilityDenial? {
        if !c.isLocalShell { return .notLocalShell }
        if !c.isOptedIn { return .notOptedIn }
        if c.isSecureEventInputEnabled { return .secureEventInput }
        if c.isCredentialPrompt { return .credentialPrompt }
        return nil
    }

    /// Inserting draft text. Everything reading needs, plus a live shell and a
    /// normal screen: on the alternate screen the characters would be a
    /// full-screen program's commands rather than a draft on a prompt.
    static func denialForDraftInsert(_ c: PaneAccessibilityContext) -> PaneAccessibilityDenial? {
        if let denial = denialForRead(c) { return denial }
        if !c.isConnected { return .notConnected }
        if c.isAlternateScreen { return .alternateScreen }
        return nil
    }

    static func isReadable(_ c: PaneAccessibilityContext) -> Bool {
        denialForRead(c) == nil
    }

    static func acceptsDraftInsert(_ c: PaneAccessibilityContext) -> Bool {
        denialForDraftInsert(c) == nil
    }
}

/// Recognises a credential prompt from the pty's line discipline.
///
/// `getpass(3)` — and everything built on it: `sudo`, `ssh`'s password and
/// passphrase prompts, `read -s` — leaves the terminal in canonical mode and
/// switches echo off. That combination is a reliable "a secret is being
/// typed right now" signal, and it is the one case where the screen must not
/// be readable even though the pane is opted in.
///
/// Raw mode (echo off *and* canonical off) is what full-screen programs like
/// vim use; that is not a credential prompt and stays readable.
enum SecureInputPolicy {
    static func isCredentialPrompt(localFlags: tcflag_t) -> Bool {
        let echoOff = (localFlags & tcflag_t(ECHO)) == 0
        let canonical = (localFlags & tcflag_t(ICANON)) != 0
        return echoOff && canonical
    }

    /// Read the line discipline off a live pty master. Returns nil when the
    /// descriptor is closed, in which case callers treat the pane as not
    /// connected rather than guessing.
    static func localFlags(forMaster fd: Int32) -> tcflag_t? {
        guard fd >= 0 else { return nil }
        var attrs = termios()
        guard tcgetattr(fd, &attrs) == 0 else { return nil }
        return attrs.c_lflag
    }
}
