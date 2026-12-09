import SwiftUI

struct IPAContainerApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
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
