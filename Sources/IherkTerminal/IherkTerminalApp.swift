import SwiftUI
import AppKit

@main
struct IherkTerminalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ConnectionStore()
    @StateObject private var sessions = SessionStore()
    @StateObject private var snippets = SnippetStore()
    @StateObject private var shortcuts = ShortcutStore()
    @StateObject private var accessibility = AccessibilityStore()

    var body: some Scene {
        WindowGroup("iherk-terminal") {
            ContentView()
                .environmentObject(store)
                .environmentObject(sessions)
                .environmentObject(snippets)
                .environmentObject(shortcuts)
                .environmentObject(accessibility)
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Connection…") {
                    NotificationCenter.default.post(name: .newConnection, object: nil)
                }
                .keyboardShortcut(shortcuts.newConnection.keyEquivalent,
                                  modifiers: shortcuts.newConnection.modifiers)
            }
            CommandGroup(after: .newItem) {
                Button("Close Pane") {
                    NotificationCenter.default.post(name: .closeCurrentTab, object: nil)
                }
                .keyboardShortcut(shortcuts.closePane.keyEquivalent,
                                  modifiers: shortcuts.closePane.modifiers)
                .disabled(sessions.tabs.isEmpty)

                Divider()

                Button("Split Right") {
                    NotificationCenter.default.post(name: .splitHorizontal, object: nil)
                }
                .keyboardShortcut(shortcuts.splitRight.keyEquivalent,
                                  modifiers: shortcuts.splitRight.modifiers)
                .disabled(sessions.tabs.isEmpty)

                Button("Split Down") {
                    NotificationCenter.default.post(name: .splitVertical, object: nil)
                }
                .keyboardShortcut(shortcuts.splitDown.keyEquivalent,
                                  modifiers: shortcuts.splitDown.modifiers)
                .disabled(sessions.tabs.isEmpty)

                Button("Toggle Snippets") {
                    NotificationCenter.default.post(name: .toggleSnippets, object: nil)
                }
                .keyboardShortcut(shortcuts.toggleSnippets.keyEquivalent,
                                  modifiers: shortcuts.toggleSnippets.modifiers)

                Divider()

                Button("New Local Terminal") {
                    NotificationCenter.default.post(name: .newLocalTerminal, object: nil)
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("Clear Terminal") {
                    NotificationCenter.default.post(name: .clearTerminal, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(sessions.tabs.isEmpty)
            }

            // Search in the focused terminal — SwiftTerm's MacTerminalView
            // implements `performTextFinderAction(_:)` and renders its own
            // find bar in response to standard NSTextFinder.Action tags.
            CommandGroup(after: .textEditing) {
                Divider()
                Button("Find…") { TerminalFind.perform(.showFindInterface) }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Find Next") { TerminalFind.perform(.nextMatch) }
                    .keyboardShortcut("g", modifiers: .command)
                Button("Find Previous") { TerminalFind.perform(.previousMatch) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Hide Find Bar") { TerminalFind.perform(.hideFindInterface) }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(shortcuts)
                .environmentObject(accessibility)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        applyDockIcon()
        // Keep ⌘-shortcuts working under non-Latin input sources.
        LayoutAgnosticShortcuts.install()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Load `Resources/AppIcon.png` and place it inside a padded 1024×1024
    /// canvas before handing it to the Dock. macOS icons are expected to
    /// leave ~10% transparent margin so the visible content matches the
    /// visual size of other apps — a raw edge-to-edge PNG otherwise renders
    /// noticeably chunkier than neighbouring icons.
    private func applyDockIcon() {
        guard let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
              let source = NSImage(contentsOf: url) else { return }

        let canvas = NSSize(width: 1024, height: 1024)
        let inset: CGFloat = 100  // ~10% safe-area margin
        let padded = NSImage(size: canvas)
        padded.lockFocus()
        source.draw(
            in: NSRect(
                x: inset,
                y: inset,
                width: canvas.width - inset * 2,
                height: canvas.height - inset * 2
            ),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        padded.unlockFocus()

        NSApp.applicationIconImage = padded
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Hang up every live session before the app image goes away. Nothing
    /// else will: the shells are our children, and whatever they started
    /// (dev servers holding ports, watchers) would otherwise be reparented to
    /// launchd and keep running with no terminal left to reach them from.
    /// This blocks briefly on purpose — there is no later run-loop turn.
    func applicationWillTerminate(_ notification: Notification) {
        ProcessReaper.reapAllNow()
    }
}

/// Dispatches a standard `NSTextFinder.Action` to the current first
/// responder, which the focused SwiftTerm view picks up and shows its own
/// find bar / advances the match.
enum TerminalFind {
    static func perform(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        NSApp.sendAction(
            #selector(NSResponder.performTextFinderAction(_:)),
            to: nil,
            from: item
        )
    }
}

extension Notification.Name {
    static let newConnection = Notification.Name("iherk.newConnection")
    static let closeCurrentTab = Notification.Name("iherk.closeCurrentTab")
    static let splitHorizontal = Notification.Name("iherk.splitHorizontal")
    static let splitVertical = Notification.Name("iherk.splitVertical")
    static let toggleSnippets = Notification.Name("iherk.toggleSnippets")
    static let newLocalTerminal = Notification.Name("iherk.newLocalTerminal")
    static let clearTerminal = Notification.Name("iherk.clearTerminal")
}
