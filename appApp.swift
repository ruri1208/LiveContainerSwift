import SwiftUI

struct IPAContainerApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(nil)
            
                .onOpenURL { url in
                    guard let action = ContainerURLRouter.parse(url) else { return }
                    switch action {
                    case .returnToHostUI:
                        
                        UserDefaults.standard.removeObject(forKey: "com.ruri.livecontainer.pendingGuestBundlePath")
                        UserDefaults.standard.removeObject(forKey: "com.ruri.livecontainer.pendingGuestExecutableName")
                    case .launchGuest(let bundleName):
                        
                        _ = bundleName
                    }
                }
        }
    }
}

@main
enum ContainerEntryPoint {
    
    private static func prepareHostTweakDirectory() {
        let hostTweaksDirectory = ContainerPaths.shared.tweaksURL
            .standardizedFileURL
        
        UserDefaults.standard.set(
            hostTweaksDirectory.path,
            forKey: "com.ruri.livecontainer.hostTweaksDir"
        )
        
        print(
            "[ContainerEntryPoint] Host Tweak directory: \(hostTweaksDirectory.path)"
        )
    }

    
    static func main() {
        
        // Save the Host Tweak path before Guest Bundle.main swizzling.
        prepareHostTweakDirectory()
        
        if AppLauncher.launchPendingGuestAtProcessEntry() {
            return
        }
        
        IPAContainerApp.main()
    }
}


import Foundation
import UIKit

enum ContainerURLAction: Equatable {
    case returnToHostUI
    case launchGuest(bundleName: String)
}

enum ContainerURLRouter {
    static let defaultScheme = "livecontainer"
    
    static func parse(_ url: URL) -> ContainerURLAction? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        
        if let bundleName = queryItems.first(where: { $0.name == "bundle-name" })?.value,
           !bundleName.isEmpty {
            if bundleName.lowercased() == "ui" || bundleName.lowercased() == "host" {
                return .returnToHostUI
            }
            return .launchGuest(bundleName: bundleName)
        }
        
        if url.host == "return" || url.path.contains("return") {
            return .returnToHostUI
        }
        
        return nil
    }
    
    
    @MainActor
    static func openURL(_ url: URL, completion: ((Bool) -> Void)? = nil) {
        UIApplication.shared.open(url, options: [:]) { accepted in
            completion?(accepted)
        }
    }
    
    static func makeReturnToHostURL(scheme: String = defaultScheme) -> URL? {
        URL(string: "\(scheme)://livecontainer-launch?bundle-name=ui")
    }
}
