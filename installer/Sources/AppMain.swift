import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MacFO4InstallerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var runner = PipelineRunner()

    var body: some Scene {
        WindowGroup("MacFO4 Builder — Fallout 4 + All 6 DLCs") {
            ContentView(runner: runner)
                .frame(minWidth: 940, minHeight: 640)
        }
        .defaultSize(width: 1100, height: 760)
    }
}
