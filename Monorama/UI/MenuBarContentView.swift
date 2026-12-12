import AppKit
import SwiftUI

/// Menu bar menu content.
struct MenuBarContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.profiles.isEmpty {
                Text("No profiles yet")
            } else {
                ForEach(model.profiles) { profile in
                    Button(profile.name) {
                        model.activate(profile)
                    }
                }
            }

            Divider()

            Button("Show Profiles") {
                showProfilesWindow()
            }

            Divider()

            Button("Quit Monorama") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear {
            model.start()
        }
    }

    private func showProfilesWindow() {
        openWindow(id: "profiles")
        NSApplication.shared.activate()
    }
}
