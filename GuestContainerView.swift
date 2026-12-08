import Foundation
import MachO
import ObjectiveC
import SwiftUI
import UIKit

struct GuestContainerView: View {
    let app: InstalledApp
    
    @State private var statusMessage = "Preparing guest image..."
    @State private var lastError = ""
    @State private var loadedImageReady = false
    @State private var fallbackRootVC: UIViewController?
    
    var body: some View {
        ZStack {
            if loadedImageReady, let fallbackRootVC {
                GuestRepresentableController(viewController: fallbackRootVC)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 14) {
                    ProgressView()
                    Text(statusMessage)
                        .font(.body)
                        .multilineTextAlignment(.center)
                    if !lastError.isEmpty {
                        Text(lastError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                }
                .padding()
            }
        }
        .navigationTitle(app.executableName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await runDirectDlopenProbe()
        }
    }
    
    @MainActor
    private func runDirectDlopenProbe() async {
        guard let bundleURL = app.appBundleURL else {
            lastError = "appBundleURL is nil"
            statusMessage = "Failed to locate app bundle"
            return
        }
        
        let executableURL = bundleURL
            .appendingPathComponent(app.executableName, isDirectory: false)
            .standardizedFileURL
        
        guard FileManager.default.fileExists(atPath: executableURL.path) else {
            lastError = "Executable missing: \(executableURL.path)"
            statusMessage = "Executable not found"
            return
        }
        
        do {
            statusMessage = "Patching and signing executable..."
            let info = try MachOEngine.read(from: executableURL)
            if info.fileType == UInt32(MH_EXECUTE) {
                try MachOEngine.patchExecutableForGuest(at: executableURL)
                try SigningEngine.signApp(at: bundleURL)
            }
            
            statusMessage = "Loading dependencies and dlopen..."
            let runtime = GuestRuntime()
            let plan = try runtime.prepare(
                bundleURL: bundleURL,
                executableName: app.executableName
            )
            guard plan.isReady else {
                let missing = plan.unresolvedDependencies.map(\.name).joined(separator: ", ")
                lastError = "Unresolved dependencies: \(missing)"
                statusMessage = "Dependency resolution failed"
                return
            }
            
            for depURL in plan.loadOrder {
                _ = dlerror()
                if dlopen(depURL.path, RTLD_NOW | RTLD_GLOBAL) == nil {
                    let msg = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
                    lastError = "Dependency dlopen failed (\(depURL.lastPathComponent)): \(msg)"
                    statusMessage = "Failed loading dependency"
                    return
                }
            }
            
            _ = dlerror()
            if dlopen(executableURL.path, RTLD_NOW | RTLD_GLOBAL) == nil {
                let msg = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
                lastError = "Executable dlopen failed: \(msg)"
                statusMessage = "Failed loading executable"
                return
            }
            
            statusMessage = "Invoking guest entry point..."
            _ = try runtime.invokeGuestEntryPoint(at: executableURL)
            
            // Inspect any newly created UIWindow or keyWindow controller for diagnostic rendering.
            if let keyWindow = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: { $0.isKeyWindow }),
               let rootVC = keyWindow.rootViewController {
                fallbackRootVC = rootVC
                loadedImageReady = true
            } else {
                statusMessage = "dlopen and entry point finished without presenting a new controller"
            }
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Guest probe failed"
        }
    }
}

private struct GuestRepresentableController: UIViewControllerRepresentable {
    let viewController: UIViewController
    
    func makeUIViewController(context: Context) -> UIViewController {
        viewController
    }
    
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
