import SwiftUI

@main
struct LidarStudioProApp: App {
    @StateObject private var store = ScanStore()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
                .tint(StudioTheme.cyan)
        }
    }
}
