import AppKit
import SwiftTerm

/// Subclass of `LocalProcessTerminalView` that registers itself for
/// drag-and-drop directly at the AppKit layer, because SwiftUI's `.onDrop`
/// modifier does not receive drag events over `NSView` regions where the
/// hosted view does not itself forward them.
final class DropAwareTerminalView: LocalProcessTerminalView {
    var onDropPayload: ((String, NSPoint, NSSize) -> Void)?
    var onDragHover: ((NSPoint?, NSSize) -> Void)?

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
            .string,
            NSPasteboard.PasteboardType("public.utf8-plain-text"),
            NSPasteboard.PasteboardType("public.plain-text"),
            NSPasteboard.PasteboardType("public.text")
        ])
    }

    // MARK: NSDraggingDestination

    /// Convert an AppKit dragging location (origin bottom-left by default) to
    /// SwiftUI-style coordinates (origin top-left) so the quadrant calculation
    /// downstream matches what the user visually sees.
    private func flippedPoint(from sender: NSDraggingInfo) -> NSPoint {
        let local = convert(sender.draggingLocation, from: nil)
        return NSPoint(x: local.x, y: bounds.height - local.y)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragHover?(flippedPoint(from: sender), bounds.size)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragHover?(flippedPoint(from: sender), bounds.size)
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
