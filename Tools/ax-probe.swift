#!/usr/bin/env swift
//
// ax-probe — a plain macOS accessibility client for iherk-terminal panes.
//
// Nothing in here is special to this app beyond one string: the AXIdentifier
// prefix panes carry. Everything else is stock `AXUIElement` calls, which is
// the point — any automation client (Dot, Claude, Antigravity, VoiceOver, a
// shell script) reaches an opted-in pane exactly this way.
//
//   swift Tools/ax-probe.swift                     # list exposed panes
//   swift Tools/ax-probe.swift --read              # print the focused pane's screen
//   swift Tools/ax-probe.swift --draft 'git status'   # put a draft at its prompt
//
// Requires the process running it (your terminal, usually) to hold
// Accessibility permission in System Settings ▸ Privacy & Security.
// Nothing here can make the shell run anything: the app refuses every
// character that would submit a line.

import AppKit
import ApplicationServices

let identifierPrefix = "com.iherk.terminal.local-pane"
let bundleID = "com.iherk.terminal"

func attribute<T>(_ element: AXUIElement, _ name: String, as type: T.Type) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func children(of element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute as String, as: [AXUIElement].self) ?? []
}

/// Depth-first walk for elements carrying our identifier prefix.
func panes(under element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 40 else { return [] }
    var found: [AXUIElement] = []
    if let id = attribute(element, kAXIdentifierAttribute as String, as: String.self),
       id.hasPrefix(identifierPrefix) {
        found.append(element)
    }
    for child in children(of: element) {
        found.append(contentsOf: panes(under: child, depth: depth + 1))
    }
    return found
}

func describe(_ pane: AXUIElement) -> String {
    let id = attribute(pane, kAXIdentifierAttribute as String, as: String.self) ?? "?"
    let role = attribute(pane, kAXRoleAttribute as String, as: String.self) ?? "?"
    let description = attribute(pane, kAXRoleDescriptionAttribute as String, as: String.self) ?? "?"
    let label = attribute(pane, kAXTitleAttribute as String, as: String.self)
        ?? attribute(pane, kAXDescriptionAttribute as String, as: String.self) ?? ""
    var focused: DarwinBoolean = false
    var settable: DarwinBoolean = false
    AXUIElementIsAttributeSettable(pane, kAXSelectedTextAttribute as CFString, &settable)
    if let isFocused = attribute(pane, kAXFocusedAttribute as String, as: Bool.self) {
        focused = DarwinBoolean(isFocused)
    }
    return """
        \(id)
          role        \(role) (\(description))
          label       \(label)
          focused     \(focused.boolValue)
          accepts draft \(settable.boolValue)
        """
}

guard AXIsProcessTrusted() else {
    FileHandle.standardError.write(Data("""
        This process does not hold Accessibility permission, so it cannot read any
        app's accessibility tree. Grant it in System Settings ▸ Privacy & Security ▸
        Accessibility to the terminal (or IDE) you are running this from, then
        re-run. iherk-terminal itself needs no permission for this.

        """.utf8))
    exit(2)
}

guard let app = NSWorkspace.shared.runningApplications.first(where: {
    $0.bundleIdentifier == bundleID || $0.localizedName == "iherk-terminal"
}) else {
    FileHandle.standardError.write(Data("iherk-terminal is not running.\n".utf8))
    exit(1)
}

let axApp = AXUIElementCreateApplication(app.processIdentifier)
let found = panes(under: axApp)

guard !found.isEmpty else {
    print("""
        No exposed panes.

        Panes are off by default. Right-click a Local Shell pane's header and
        turn on "Allow Accessibility Access". SSH panes can never be exposed.
        """)
    exit(0)
}

/// The focused pane if the app has one of ours focused, otherwise the first.
let focusedElement = attribute(axApp, kAXFocusedUIElementAttribute as String, as: AXUIElement.self)
let target = found.first { pane in
    guard let focusedElement else { return false }
    return CFEqual(pane, focusedElement)
} ?? found[0]

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    print("Exposed panes (\(found.count)):\n")
    found.forEach { print(describe($0) + "\n") }
    exit(0)
}

switch arguments[0] {
case "--read":
    print(describe(target) + "\n")
    print("--- visible text ---")
    print(attribute(target, kAXValueAttribute as String, as: String.self) ?? "(not readable right now)")

case "--draft":
    guard arguments.count > 1 else {
        FileHandle.standardError.write(Data("usage: --draft <text>\n".utf8))
        exit(64)
    }
    let result = AXUIElementSetAttributeValue(
        target, kAXSelectedTextAttribute as CFString, arguments[1] as CFTypeRef
    )
    print(result == .success
          ? "Draft sent. It sits at the prompt; the app never presses Return for you."
          : "Refused (AXError \(result.rawValue)). The pane may be shut, or the text may contain a control character.")

default:
    FileHandle.standardError.write(Data("unknown option \(arguments[0])\n".utf8))
    exit(64)
}
