import XCTest
import AppKit
@testable import IherkTerminal

/// Exercises the surface an automation client actually touches.
///
/// An out-of-process client reads `AXRole`, `AXValue`, `AXIdentifier` and
/// friends through `AXUIElementCopyAttributeValue`, which AppKit answers by
/// calling exactly the `accessibility*()` methods asserted here — so these
/// tests cover the client-visible contract without needing a trusted process.
/// The pty is replaced by a context override and synthetic screen content, so
/// no shell is spawned and nothing is executed.
@MainActor
final class TerminalPaneAccessibilitySurfaceTests: XCTestCase {

    private func makeView(
        context: PaneAccessibilityContext,
        screen: String = "",
        title: String = "Local Shell"
    ) -> (DropAwareTerminalView, Box<[String]>) {
        let view = DropAwareTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.accessibilityDescriptor = PaneAccessibilityDescriptor(
            sessionID: UUID(),
            isLocalShell: context.isLocalShell,
            paneTitle: title,
            isConnected: context.isConnected,
            isOptedIn: context.isOptedIn
        )
        view.accessibilityContextOverride = context
        let drafts = Box<[String]>([])
        view.accessibilityDraftInsert = { drafts.value.append($0) }
        if !screen.isEmpty { view.feed(text: screen) }
        return (view, drafts)
    }

    private var openContext: PaneAccessibilityContext {
        PaneAccessibilityContext(isLocalShell: true, isOptedIn: true, isConnected: true)
    }

    // MARK: Off by default

    /// The state every pane starts in: no descriptor, no grant, nothing to see.
    func testPaneWithNoGrantExposesNoTerminalText() {
        let view = DropAwareTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.feed(text: "secret-output\r\n")
        XCTAssertFalse(view.isPaneAccessibilityExposed)
        XCTAssertNotEqual(view.accessibilityRole(), .textArea)
        XCTAssertNil(view.accessibilityValue() as? String)
        XCTAssertFalse(view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilitySelectedText(_:))))
    }

    func testSshPaneIsNotExposedEvenWhenOptedIn() {
        var context = openContext
        context.isLocalShell = false
        let (view, _) = makeView(context: context, screen: "ssh-only-output\r\n")
        XCTAssertFalse(view.isPaneAccessibilityExposed)
        XCTAssertNil(view.accessibilityValue() as? String)
    }

    func testOptedOutLocalPaneIsNotExposed() {
        var context = openContext
        context.isOptedIn = false
        let (view, _) = makeView(context: context, screen: "local-output\r\n")
        XCTAssertFalse(view.isPaneAccessibilityExposed)
        XCTAssertNil(view.accessibilityValue() as? String)
    }

    // MARK: Identifying the pane

    func testExposedPaneAdvertisesAStandardTextAreaWithOurIdentifier() throws {
        let (view, _) = makeView(context: openContext, screen: "$ \r\n", title: "Build box")
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityRole(), .textArea)
        XCTAssertEqual(view.accessibilityRoleDescription(), PaneAccessibility.roleDescription)
        XCTAssertEqual(view.accessibilityLabel(), "Build box")
        XCTAssertEqual(view.accessibilityHelp(), PaneAccessibility.helpText)

        let descriptor = try XCTUnwrap(view.accessibilityDescriptor)
        XCTAssertEqual(
            PaneAccessibility.sessionID(fromIdentifier: view.accessibilityIdentifier()),
            descriptor.sessionID
        )
    }

    // MARK: Reading the visible text

    func testValueIsTheVisibleScreen() throws {
        let (view, _) = makeView(context: openContext, screen: "$ echo hi\r\nhi\r\n$ \r\n")
        let value = try XCTUnwrap(view.accessibilityValue() as? String)
        XCTAssertEqual(value, "$ echo hi\nhi\n$")
        XCTAssertEqual(view.accessibilityNumberOfCharacters(), (value as NSString).length)
        XCTAssertEqual(
            view.accessibilityVisibleCharacterRange(),
            NSRange(location: 0, length: (value as NSString).length)
        )
    }

    /// More output than fits on screen: the overflow goes to scrollback, and
    /// scrollback is not part of the surface.
    func testScrollbackAboveTheFoldIsNotReadable() throws {
        let lines = (1...400).map { "line-\(String(format: "%03d", $0))" }.joined(separator: "\r\n")
        let (view, _) = makeView(context: openContext, screen: lines + "\r\n")
        let value = try XCTUnwrap(view.accessibilityValue() as? String)

        XCTAssertTrue(value.contains("line-400"), "the last line should be on screen")
        XCTAssertFalse(value.contains("line-001"), "the first line scrolled off and must not be exposed")
        let visibleCount = value.split(separator: "\n").count
        XCTAssertLessThan(visibleCount, 400)
    }

    func testLineAccessorsAgreeWithTheValue() throws {
        let (view, _) = makeView(context: openContext, screen: "alpha\r\nbeta\r\ngamma\r\n")
        let value = try XCTUnwrap(view.accessibilityValue() as? String) as NSString
        for line in 0..<3 {
            let range = view.accessibilityRange(forLine: line)
            XCTAssertNotEqual(range.location, NSNotFound)
            XCTAssertEqual(view.accessibilityLine(for: range.location), line)
            XCTAssertEqual(view.accessibilityString(for: range), value.substring(with: range))
        }
        XCTAssertEqual(view.accessibilityString(for: NSRange(location: 0, length: 5)), "alpha")
    }

    func testOutOfBoundsRangeReturnsNothingRatherThanTrapping() {
        let (view, _) = makeView(context: openContext, screen: "alpha\r\n")
        XCTAssertNil(view.accessibilityString(for: NSRange(location: 0, length: 9_999)))
        XCTAssertNil(view.accessibilityString(for: NSRange(location: -1, length: 2)))
    }

    // MARK: Entering draft text

    func testDraftTextReachesTheTerminalWithoutASubmit() {
        let (view, drafts) = makeView(context: openContext, screen: "$ \r\n")
        XCTAssertTrue(view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilitySelectedText(_:))))

        view.setAccessibilitySelectedText("git status --short\n")

        XCTAssertEqual(drafts.value, ["git status --short"])
        XCTAssertFalse(drafts.value.contains { $0.contains("\n") || $0.contains("\r") })
    }

    func testMultiLinePayloadIsRefusedEntirely() {
        let (view, drafts) = makeView(context: openContext, screen: "$ \r\n")
        view.setAccessibilitySelectedText("echo one\necho two")
        XCTAssertTrue(drafts.value.isEmpty)
    }

    func testControlSequencePayloadIsRefused() {
        let (view, drafts) = makeView(context: openContext, screen: "$ \r\n")
        view.setAccessibilitySelectedText("\u{1B}[2J")
        view.setAccessibilitySelectedText("tab\there")
        XCTAssertTrue(drafts.value.isEmpty)
    }

    func testOverlongPayloadIsRefused() {
        let (view, drafts) = makeView(context: openContext, screen: "$ \r\n")
        view.setAccessibilitySelectedText(String(repeating: "x", count: AccessibilityDraftText.maxLength + 1))
        XCTAssertTrue(drafts.value.isEmpty)
    }

    func testValueIsNotSettable() {
        let (view, _) = makeView(context: openContext, screen: "$ \r\n")
        XCTAssertFalse(view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilityValue(_:))))
    }

    // MARK: Shutting on secrets

    func testCredentialPromptHidesTheScreenAndRefusesDrafts() {
        var context = openContext
        context.isCredentialPrompt = true
        let (view, drafts) = makeView(context: context, screen: "Password for dev3: \r\n")

        XCTAssertNil(view.accessibilityValue() as? String)
        XCTAssertFalse(view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilitySelectedText(_:))))
        view.setAccessibilitySelectedText("hunter2")
        XCTAssertTrue(drafts.value.isEmpty)
    }

    func testSecureEventInputHidesTheScreen() {
        var context = openContext
        context.isSecureEventInputEnabled = true
        let (view, _) = makeView(context: context, screen: "whatever\r\n")
        XCTAssertNil(view.accessibilityValue() as? String)
    }

    func testAlternateScreenStaysReadableButRefusesDrafts() {
        var context = openContext
        context.isAlternateScreen = true
        let (view, drafts) = makeView(context: context, screen: "~ vim buffer\r\n")

        XCTAssertNotNil(view.accessibilityValue() as? String)
        XCTAssertFalse(view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilitySelectedText(_:))))
        view.setAccessibilitySelectedText("dd")
        XCTAssertTrue(drafts.value.isEmpty)
    }

    func testDisconnectedPaneRefusesDrafts() {
        var context = openContext
        context.isConnected = false
        let (view, drafts) = makeView(context: context, screen: "[exited]\r\n")

        XCTAssertNotNil(view.accessibilityValue() as? String)
        view.setAccessibilitySelectedText("ls")
        XCTAssertTrue(drafts.value.isEmpty)
    }

    /// Revoking the grant takes effect on the very next read — the gate is
    /// recomputed per call, never cached.
    func testRevokingAccessTakesEffectImmediately() {
        let (view, _) = makeView(context: openContext, screen: "visible\r\n")
        XCTAssertNotNil(view.accessibilityValue() as? String)

        var revoked = openContext
        revoked.isOptedIn = false
        view.accessibilityContextOverride = revoked

        XCTAssertNil(view.accessibilityValue() as? String)
    }
}

/// Reference box so a `@Sendable`-ish capture can collect what the view sent.
private final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}
