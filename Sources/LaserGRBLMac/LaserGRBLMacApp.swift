import SwiftUI
import AppKit

@MainActor
final class HanBurnAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: LaserModel?
    var openMainWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // A running SD job or USB stream still needs its controller session.
        model?.isSending != true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        if let window = sender.windows.first(where: { $0.isMiniaturized }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            return false
        }
        guard let openMainWindow else { return true }
        openMainWindow()
        return false
    }
}

private struct HanBurnMainWindow: View {
    @ObservedObject var model: LaserModel
    let delegate: HanBurnAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(model: model)
            .frame(minWidth: 900, minHeight: 650)
            .onAppear {
                delegate.model = model
                let open = openWindow
                delegate.openMainWindow = { open(id: "hanburn-main") }
            }
    }
}

@main
struct LaserGRBLMacApp: App {
    @StateObject private var model = LaserModel()
    @NSApplicationDelegateAdaptor(HanBurnAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("HanBurn", id: "hanburn-main") {
            HanBurnMainWindow(model: model, delegate: delegate)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 820)
        .windowResizability(.contentMinSize)
    }
}
