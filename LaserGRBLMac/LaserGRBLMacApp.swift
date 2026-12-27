import SwiftUI

@main
struct LaserGRBLMacApp: App {
    @StateObject private var model = LaserModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 650)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 820)
        .windowResizability(.contentMinSize)
    }
}
