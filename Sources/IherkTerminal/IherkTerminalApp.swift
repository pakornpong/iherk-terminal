import SwiftUI
import AppKit

@main
struct IherkTerminalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ConnectionStore()
    @StateObject private var sessions = SessionStore()
    @StateObject private var snippets = SnippetStore()

    var body: some Scene {
        WindowGroup("iherk-terminal") {
            ContentView()
                .environmentObject(store)
                .environmentObject(sessions)
                .environmentObject(snippets)
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Connection…") {
                    NotificationCenter.default.post(name: .newConnection, object: nil)
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .newItem) {
                Button("Close Pane") {
                    NotificationCenter.default.post(name: .closeCurrentTab, object: nil)
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(sessions.tabs.isEmpty)

                Divider()

                Button("Split Right") {
                    NotificationCenter.default.post(name: .splitHorizontal, object: nil)
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(sessions.tabs.isEmpty)

                Button("Split Down") {
                    NotificationCenter.default.post(name: .splitVertical, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(sessions.tabs.isEmpty)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension Notification.Name {
    static let newConnection = Notification.Name("iherk.newConnection")
    static let closeCurrentTab = Notification.Name("iherk.closeCurrentTab")
    static let splitHorizontal = Notification.Name("iherk.splitHorizontal")
    static let splitVertical = Notification.Name("iherk.splitVertical")
}
