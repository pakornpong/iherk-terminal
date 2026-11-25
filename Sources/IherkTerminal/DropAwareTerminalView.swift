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

    // MARK: Keyboard

    /// ⌃-combinations are offered to the view hierarchy as key equivalents
    /// before `keyDown` ever runs, and something in that pass swallows them —
    /// so the control byte is put on the pty from here. Only the case a
    /// non-Latin layout breaks is taken over; see `controlBytes(for:)`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Every pane in the window is offered the equivalent and the first to
        // claim it wins, which is not necessarily the focused pane — so only
        // the pane holding the keyboard may put bytes on its pty.
        guard isFocusedPane, let bytes = LayoutAgnosticShortcuts.controlBytes(for: event) else {
            return super.performKeyEquivalent(with: event)
        }
        send(bytes)
        return true
    }

    /// True when this view (or something inside it) holds first responder.
    private var isFocusedPane: Bool {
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
}
