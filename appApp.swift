import SwiftUI

struct IPAContainerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(nil)
        }
    }
}

@main
enum ContainerEntryPoint {
    static func main() {
        if AppLauncher.launchPendingGuestAtProcessEntry() {
            return
        }
        IPAContainerApp.main()
    }
}
