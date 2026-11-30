import SwiftUI
import FKeysKit

@main
struct FKeysApp: App {
    var body: some Scene {
        MenuBarExtra("FKeys", systemImage: "keyboard") {
            Button("Quit FKeys") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
