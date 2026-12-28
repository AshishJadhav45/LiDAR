import SwiftUI

struct RootTabView: View {
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ScanHubView()
                .tabItem {
                    Label("Scan", systemImage: "viewfinder.circle.fill")
                }
                .tag(0)

            LibraryView()
                .tabItem {
                    Label("Library", systemImage: "cube.transparent.fill")
                }
                .tag(1)

            MeasureView()
                .tabItem {
                    Label("Measure", systemImage: "ruler.fill")
                }
                .tag(2)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .tag(3)
        }
    }
}
