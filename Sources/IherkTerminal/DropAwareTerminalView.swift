import AppKit
import SwiftTerm

/// Subclass of `LocalProcessTerminalView` that registers itself for
/// drag-and-drop directly at the AppKit layer, because SwiftUI's `.onDrop`
/// modifier does not receive drag events over `NSView` regions where the
/// hosted view does not itself forward them.
final class DropAwareTerminalView: LocalProcessTerminalView {
    var onDropPayload: ((String, NSPoint, NSSize) -> Void)?
    var onDragHover: ((NSPoint?, NSSize) -> Void)?
    /// Called when files are dropped from Finder (or any file-URL source).
    var onDropFiles: (([URL]) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonSetup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonSetup()
    }

    private func commonSetup() {
        registerForDraggedTypes([
            .fileURL,
            .URL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            .string,
            NSPasteboard.PasteboardType("public.utf8-plain-text"),
            NSPasteboard.PasteboardType("public.plain-text"),
            NSPasteboard.PasteboardType("public.text")
        ])
    }

    // MARK: Focus

    /// Called when the user picks this pane. The terminal body is an `NSView`,
    /// so a click inside it is consumed down here and never reaches the
    /// SwiftUI tap gesture wrapping the pane — this report is the only way the
    /// app learns that its focused pane should move.
    var onFocusRequested: (() -> Void)?

    /// A click picks the pane in both senses that matter: the keyboard moves
    /// here, and the app is told to move the focus it draws the border from
    /// and sends snippets to. Reporting unconditionally covers the case where
    /// this pane already holds the keyboard but the app's focus sits on
    /// another one — a header click leaves things exactly that way.
    ///
    /// `becomeFirstResponder` would be the natural place for the report, but
    /// SwiftTerm declares it `public` rather than `open`, so it cannot be
    /// overridden from here.
    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        onFocusRequested?()
        super.mouseDown(with: event)
    }

    // MARK: Keyboard

    /// True when this view (or something inside it) holds first responder.
    var isFocusedPane: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder === self { return true }
        return (responder as? NSView)?.isDescendant(of: self) ?? false
    }

    // MARK: NSDraggingDestination

    /// Convert an AppKit dragging location (origin bottom-left by default) to
    /// SwiftUI-style coordinates (origin top-left) so the quadrant calculation
    /// downstream matches what the user visually sees.
    private func flippedPoint(from sender: NSDraggingInfo) -> NSPoint {
        let local = convert(sender.draggingLocation, from: nil)
        return NSPoint(x: local.x, y: bounds.height - local.y)
    }

    /// File URLs carried by a drag, if any. Finder drags expose
    /// `public.file-url` rather than plain text, so they need their own path.
    private func fileURLs(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: options
        ) as? [URL], !urls.isEmpty else { return [] }
        return urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // A file drag inserts a path; it never splits the pane, so skip the
        // quadrant hover highlight for it.
        if fileURLs(from: sender).isEmpty {
            onDragHover?(flippedPoint(from: sender), bounds.size)
        }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if fileURLs(from: sender).isEmpty {
            onDragHover?(flippedPoint(from: sender), bounds.size)
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHover?(nil, bounds.size)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragHover?(nil, bounds.size)

        let urls = fileURLs(from: sender)
        if !urls.isEmpty {
            onDropFiles?(urls)
            return true
        }

        let pb = sender.draggingPasteboard
        let payload =
            pb.string(forType: .string) ??
            pb.string(forType: NSPasteboard.PasteboardType("public.utf8-plain-text")) ??
            pb.string(forType: NSPasteboard.PasteboardType("public.plain-text")) ??
            pb.string(forType: NSPasteboard.PasteboardType("public.text"))
        guard let payload else { return false }
        onDropPayload?(payload, flippedPoint(from: sender), bounds.size)
        return true
    }

    // MARK: Accessibility (vendor-neutral automation surface)

    /// Identity and state of the pane this view draws, pushed down by
    /// `SessionController`. Nil — the state every view starts in — means the
    /// pane is not exposed to accessibility at all.
    var accessibilityDescriptor: PaneAccessibilityDescriptor?

    /// Where sanitized draft text is delivered. `SessionController` installs a
    /// handler so delivery is gated on its own notion of a live session;
    /// without one the view writes to its pty directly.
    var accessibilityDraftInsert: ((String) -> Void)?

    /// Test seam: stands in for the live pty and system probes so the gate can
    /// be exercised without a shell, a password prompt or secure event input.
    var accessibilityContextOverride: PaneAccessibilityContext?

    /// Visible lines when this pane is exposed, nil when it is not. Every
    /// override below starts here and defers to `super` on nil, so a pane that
    /// was never opted in behaves exactly as it did before this surface
    /// existed.
    private func exposedLines() -> [String]? {
        guard isPaneAccessibilityExposed else { return nil }
        return AccessibilityScreenText.lines(from: paneAccessibilityScreen())
    }

    override func isAccessibilityElement() -> Bool {
        isPaneAccessibilityExposed ? true : super.isAccessibilityElement()
    }

    /// The stock text-area role on purpose: a client that understands nothing
    /// about this app still knows how to read and type into an `AXTextArea`.
    override func accessibilityRole() -> NSAccessibility.Role? {
        isPaneAccessibilityExposed ? .textArea : super.accessibilityRole()
    }

    override func accessibilityRoleDescription() -> String? {
        isPaneAccessibilityExposed ? PaneAccessibility.roleDescription : super.accessibilityRoleDescription()
    }

    override func accessibilityLabel() -> String? {
        guard isPaneAccessibilityExposed, let descriptor = accessibilityDescriptor else {
            return super.accessibilityLabel()
        }
        return descriptor.paneTitle.isEmpty ? "Local Shell" : descriptor.paneTitle
    }

    /// How a client picks this pane out of the window: the identifier is
    /// stable, prefixed, and carries the pane's session id.
    override func accessibilityIdentifier() -> String {
        guard isPaneAccessibilityExposed, let descriptor = accessibilityDescriptor else {
            return super.accessibilityIdentifier()
        }
        return PaneAccessibility.identifier(for: descriptor.sessionID)
    }

    override func accessibilityHelp() -> String? {
        isPaneAccessibilityExposed ? PaneAccessibility.helpText : super.accessibilityHelp()
    }

    override func isAccessibilityFocused() -> Bool {
        isPaneAccessibilityExposed ? isFocusedPane : super.isAccessibilityFocused()
    }

    override func accessibilityValue() -> Any? {
        guard let lines = exposedLines() else { return super.accessibilityValue() }
        return lines.joined(separator: "\n")
    }

    override func accessibilityNumberOfCharacters() -> Int {
        guard let lines = exposedLines() else { return super.accessibilityNumberOfCharacters() }
        return AccessibilityScreenText.totalLength(of: lines)
    }

    /// Everything readable is on screen, so the visible range is the whole
    /// value — there is no hidden remainder to ask for.
    override func accessibilityVisibleCharacterRange() -> NSRange {
        guard let lines = exposedLines() else { return super.accessibilityVisibleCharacterRange() }
        return NSRange(location: 0, length: AccessibilityScreenText.totalLength(of: lines))
    }

    /// An empty range at the cursor. Reported so `AXSelectedText` has a
    /// meaning; the pane never offers a selection of its own.
    override func accessibilitySelectedTextRange() -> NSRange {
        guard let lines = exposedLines() else { return super.accessibilitySelectedTextRange() }
        let source = paneAccessibilityScreen()
        let caret = AccessibilityScreenText.caretOffset(in: lines, cursor: source.cursorPosition)
        return NSRange(location: caret, length: 0)
    }

    override func accessibilitySelectedText() -> String? {
        isPaneAccessibilityExposed ? "" : super.accessibilitySelectedText()
    }

    /// The one write on the whole surface. Setting `AXSelectedText` is the
    /// standard "type this here" gesture, and here it means exactly one thing:
    /// put the text at the prompt as a draft. It cannot submit — the sanitizer
    /// refuses every character that would — and there is no other setter, so
    /// there is no way to ask this pane to run anything.
    override func setAccessibilitySelectedText(_ accessibilitySelectedText: String?) {
        guard let text = accessibilitySelectedText else { return }
        insertPaneAccessibilityDraft(text)
    }

    override func accessibilityString(for range: NSRange) -> String? {
        guard let lines = exposedLines() else { return super.accessibilityString(for: range) }
        let value = lines.joined(separator: "\n") as NSString
        guard range.location >= 0, range.length >= 0,
              range.location + range.length <= value.length else { return nil }
        return value.substring(with: range)
    }

    override func accessibilityLine(for index: Int) -> Int {
        guard let lines = exposedLines() else { return super.accessibilityLine(for: index) }
        return AccessibilityScreenText.lineIndex(forOffset: index, in: lines)
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        guard let lines = exposedLines() else { return super.accessibilityRange(forLine: line) }
        return AccessibilityScreenText.range(forLine: line, in: lines)
    }

    override func accessibilityInsertionPointLineNumber() -> Int {
        guard let lines = exposedLines() else { return super.accessibilityInsertionPointLineNumber() }
        let source = paneAccessibilityScreen()
        let caret = AccessibilityScreenText.caretOffset(in: lines, cursor: source.cursorPosition)
        return AccessibilityScreenText.lineIndex(forOffset: caret, in: lines)
    }

    /// `AXValue` stays read-only: replacing a terminal's screen is meaningless
    /// and a settable one invites a client to try. `AXSelectedText` is settable
    /// only while the pane actually accepts a draft, so a client can tell a
    /// shut pane from an open one before it writes.
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) {
            return isPaneAccessibilityExposed ? false : super.isAccessibilitySelectorAllowed(selector)
        }
        if selector == #selector(setAccessibilitySelectedText(_:)) {
            return PaneAccessibilityGate.acceptsDraftInsert(paneAccessibilityContext())
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
