import XCTest
import Darwin
@testable import IherkTerminal

final class PaneAccessibilityGateTests: XCTestCase {

    /// A pane with every gate open. Individual tests close one at a time, so a
    /// failure names exactly which guard stopped working.
    private var open: PaneAccessibilityContext {
        PaneAccessibilityContext(
            isLocalShell: true,
            isOptedIn: true,
            isConnected: true,
            isCredentialPrompt: false,
            isSecureEventInputEnabled: false,
            isAlternateScreen: false
        )
    }

    func testDefaultContextIsClosed() {
        let context = PaneAccessibilityContext()
        XCTAssertEqual(PaneAccessibilityGate.denialForRead(context), .notLocalShell)
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .notLocalShell)
    }

    func testFullyOpenPaneReadsAndAcceptsDrafts() {
        XCTAssertNil(PaneAccessibilityGate.denialForRead(open))
        XCTAssertNil(PaneAccessibilityGate.denialForDraftInsert(open))
    }

    func testSshPanesAreNeverExposedEvenWhenOptedIn() {
        var context = open
        context.isLocalShell = false
        XCTAssertEqual(PaneAccessibilityGate.denialForRead(context), .notLocalShell)
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .notLocalShell)
    }

    func testOptInIsRequired() {
        var context = open
        context.isOptedIn = false
        XCTAssertEqual(PaneAccessibilityGate.denialForRead(context), .notOptedIn)
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .notOptedIn)
    }

    func testCredentialPromptClosesBothDirections() {
        var context = open
        context.isCredentialPrompt = true
        XCTAssertEqual(PaneAccessibilityGate.denialForRead(context), .credentialPrompt)
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .credentialPrompt)
    }

    func testSecureEventInputClosesBothDirections() {
        var context = open
        context.isSecureEventInputEnabled = true
        XCTAssertEqual(PaneAccessibilityGate.denialForRead(context), .secureEventInput)
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .secureEventInput)
    }

    /// A pane whose shell has exited still shows its last screen, but there is
    /// nothing to type into.
    func testDisconnectedPaneStaysReadableButRefusesDrafts() {
        var context = open
        context.isConnected = false
        XCTAssertNil(PaneAccessibilityGate.denialForRead(context))
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .notConnected)
    }

    /// Inside vim or less the characters would be that program's commands, not
    /// a draft sitting on a prompt — so writes stop while reads continue.
    func testAlternateScreenStaysReadableButRefusesDrafts() {
        var context = open
        context.isAlternateScreen = true
        XCTAssertNil(PaneAccessibilityGate.denialForRead(context))
        XCTAssertEqual(PaneAccessibilityGate.denialForDraftInsert(context), .alternateScreen)
    }
}

final class SecureInputPolicyTests: XCTestCase {

    private func flags(echo: Bool, canonical: Bool) -> tcflag_t {
        var value: tcflag_t = 0
        if echo { value |= tcflag_t(ECHO) }
        if canonical { value |= tcflag_t(ICANON) }
        return value
    }

    /// getpass(3): canonical line input, echo off. sudo, ssh passphrase
    /// prompts and `read -s` all land here.
    func testCanonicalWithEchoOffIsACredentialPrompt() {
        XCTAssertTrue(SecureInputPolicy.isCredentialPrompt(localFlags: flags(echo: false, canonical: true)))
    }

    func testOrdinaryPromptIsNotACredentialPrompt() {
        XCTAssertFalse(SecureInputPolicy.isCredentialPrompt(localFlags: flags(echo: true, canonical: true)))
    }

    /// Raw mode — echo off *and* canonical off — is a full-screen program
    /// (vim, htop), not a secret being typed.
    func testRawModeIsNotACredentialPrompt() {
        XCTAssertFalse(SecureInputPolicy.isCredentialPrompt(localFlags: flags(echo: false, canonical: false)))
    }

    func testClosedDescriptorHasNoFlags() {
        XCTAssertNil(SecureInputPolicy.localFlags(forMaster: -1))
    }

    /// The real thing: a pty whose slave switches echo off is visible from the
    /// master side, which is the only side the app holds.
    func testLiveLineDisciplineIsReadableFromTheMasterSide() throws {
        var master: Int32 = 0
        var slave: Int32 = 0
        guard openpty(&master, &slave, nil, nil, nil) == 0 else {
            throw XCTSkip("openpty unavailable")
        }
        defer { close(master); close(slave) }

        let before = try XCTUnwrap(SecureInputPolicy.localFlags(forMaster: master))
        XCTAssertFalse(SecureInputPolicy.isCredentialPrompt(localFlags: before))

        var attrs = termios()
        XCTAssertEqual(tcgetattr(slave, &attrs), 0)
        attrs.c_lflag &= ~tcflag_t(ECHO)
        XCTAssertEqual(tcsetattr(slave, TCSANOW, &attrs), 0)

        let after = try XCTUnwrap(SecureInputPolicy.localFlags(forMaster: master))
        XCTAssertTrue(SecureInputPolicy.isCredentialPrompt(localFlags: after))
    }
}

final class PaneAccessibilityIdentifierTests: XCTestCase {

    func testIdentifierRoundTrips() {
        let session = UUID()
        let identifier = PaneAccessibility.identifier(for: session)
        XCTAssertTrue(identifier.hasPrefix(PaneAccessibility.identifierPrefix))
        XCTAssertEqual(PaneAccessibility.sessionID(fromIdentifier: identifier), session)
    }

    func testForeignIdentifiersAreNotOurs() {
        XCTAssertNil(PaneAccessibility.sessionID(fromIdentifier: "AXTextArea"))
        XCTAssertNil(PaneAccessibility.sessionID(fromIdentifier: PaneAccessibility.identifierPrefix))
        XCTAssertNil(PaneAccessibility.sessionID(fromIdentifier: PaneAccessibility.identifierPrefix + ".not-a-uuid"))
    }
}
