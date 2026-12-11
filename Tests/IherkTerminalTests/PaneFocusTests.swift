import XCTest
import AppKit
@testable import IherkTerminal

/// The app keeps its own notion of which pane is focused
/// (`Tab.focusedSessionID`), and that is what the blue border, the snippet
/// panel, Ctrl-L and the split / close commands all follow. The terminal body
/// is an `NSView`, so a click inside it never reaches the SwiftUI tap gesture
/// around the pane — the view has to report the focus itself. These tests pin
/// that report down.
@MainActor
final class PaneFocusTests: XCTestCase {

    private func makeHostedView() -> (DropAwareTerminalView, NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let view = DropAwareTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView?.addSubview(view)
        return (view, window)
    }

    private func leftClick(in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
    }

    /// Clicking a pane that does not hold the keyboard must both report the
    /// focus and take the keyboard, so the border, the snippet target and
    /// where typing goes all end up on the pane the user clicked.
    func testClickOnUnfocusedPaneAsksForFocusAndTakesKeyboard() {
        let (view, window) = makeHostedView()
        let other = NSTextField(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(other)
        XCTAssertTrue(window.makeFirstResponder(other))

        var asked = 0
        view.onFocusRequested = { asked += 1 }
        view.mouseDown(with: leftClick(in: window))

        XCTAssertEqual(asked, 1)
        XCTAssertTrue(window.firstResponder === view)
    }

    /// Clicking a pane that already holds the keyboard reports nothing through
    /// `becomeFirstResponder`, but the app's focus can still be on another
    /// pane — a header click puts it there without moving the keyboard. The
    /// click itself has to report too.
    func testClickOnAlreadyFocusedPaneAsksForFocus() {
        let (view, window) = makeHostedView()
        XCTAssertTrue(window.makeFirstResponder(view))

        var asked = 0
        view.onFocusRequested = { asked += 1 }
        view.mouseDown(with: leftClick(in: window))

        XCTAssertEqual(asked, 1)
    }

    /// No handler installed is the state every view starts in, and it must not
    /// change how the view behaves.
    func testNoHandlerIsHarmless() {
        let (view, window) = makeHostedView()
        XCTAssertTrue(window.makeFirstResponder(view))
        view.mouseDown(with: leftClick(in: window))
    }
}
