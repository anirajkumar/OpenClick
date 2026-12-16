import SwiftUI

@main
struct OpenClickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    // No main window: OpenClick lives in the menu bar (see StatusItemController).
    var body: some Scene {
        Settings { EmptyView() }
    }
}
