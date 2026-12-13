import SwiftUI

@main
struct MonoramaApp: App {
    @StateObject private var model = AppModel(controlServer: ControlServer())

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(model: model)
        } label: {
            Image(systemName: "display.2")
                .accessibilityLabel("Monorama")
                .task { model.start() }
        }
        .menuBarExtraStyle(.menu)

        Window("Monorama Profiles", id: "profiles") {
            ProfileManagerView(model: model)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 980, height: 640)
        .windowResizability(.contentMinSize)
    }
}
