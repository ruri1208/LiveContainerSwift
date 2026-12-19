//
// TweakLoader.swift
// App
//
// Host-side external dylib loader.
//

import Foundation
import Darwin
import UIKit

enum TweakLogStore {
    private static let lock = NSLock()
    private static var entries: [String] = []
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    
    static func append(_ message: String) {
        let timestamp = formatter.string(from: Date())
        let line = "[\(timestamp)] \(message)"
        NSLog("%@", line)
        
        lock.lock()
        entries.append(line)
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
        lock.unlock()
        
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .tweakLogDidUpdate, object: nil)
        }
    }
    
    static func allText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return entries.isEmpty ? "No tweak logs recorded yet." : entries.joined(separator: "\n")
    }
    
    static func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
        
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .tweakLogDidUpdate, object: nil)
        }
    }
}

extension Notification.Name {
    static let tweakLogDidUpdate = Notification.Name("com.ruri.livecontainer.tweakLogDidUpdate")
}

struct TweakLoadFailure {
    let fileName: String
    let message: String
}

struct TweakLoadReport {
    let loaded: [String]
    let failures: [TweakLoadFailure]
    
    var hasFailures: Bool {
        !failures.isEmpty
    }
}

// Retains handles for the lifetime of the Host process.
private final class TweakLoadedHandleStore: @unchecked Sendable {
    
    static let shared = TweakLoadedHandleStore()
    
    private let lock = NSLock()
    private var handles: [UnsafeMutableRawPointer] = []
    private var loadedPaths: Set<String> = []
    
    private init() {}
    
    func contains(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadedPaths.contains(path)
    }
    
    func retain(_ handle: UnsafeMutableRawPointer, path: String) {
        lock.lock()
        defer { lock.unlock() }
        
        guard !loadedPaths.contains(path) else { return }
        
        handles.append(handle)
        loadedPaths.insert(path)
    }
}

// MARK: - Loader

enum TweakLoader {
    
    private static func loadTweakBinary(
        at url: URL
    ) -> TweakLoadFailure? {
        
        let binaryURL = url.standardizedFileURL
        let path = binaryURL.path
        
        guard FileManager.default.fileExists(atPath: path) else {
            return TweakLoadFailure(
                fileName: url.lastPathComponent,
                message: "Tweak binary does not exist."
            )
        }
        
        guard !TweakLoadedHandleStore.shared.contains(path) else {
            return nil
        }
        
        _ = dlerror()
        
        guard let handle = dlopen(
            path,
            RTLD_NOW | RTLD_GLOBAL
        ) else {
            let message = dlerror().map {
                String(cString: $0)
            } ?? "Unknown dynamic loading error."
            
            return TweakLoadFailure(
                fileName: url.lastPathComponent,
                message: message
            )
        }
        
        TweakLoadedHandleStore.shared.retain(
            handle,
            path: path
        )
        
        return nil
    }
    
    /// Loads enabled, self-contained Tweaks.
    /// Runs after Guest dependencies and executable are dlopened, before invoking Guest entry point.
    static func loadEnabledTweaks(
        hostBundleURL: URL,
        hostBundleIdentifier: String
    ) -> TweakLoadReport {
        
        let metadataURL = TweakStore.metadataURL
        TweakLogStore.append("Loading tweaks metadata from: \(metadataURL.path)")
        
        guard let data = try? Data(contentsOf: metadataURL),
              let records = try? JSONDecoder().decode(
                [TweakRecord].self,
                from: data
              ) else {
            TweakLogStore.append("No tweaks metadata found or failed to decode.")
            return TweakLoadReport(loaded: [], failures: [])
        }
        
        let enabledRecords = records.filter { $0.isEnabled }
        TweakLogStore.append("Found \(records.count) total tweaks, \(enabledRecords.count) enabled.")
        
        var loaded: [String] = []
        var failures: [TweakLoadFailure] = []
        
        for record in enabledRecords {
            let fileURL = TweakStore.fileURL(for: record)
            let path = fileURL.standardizedFileURL.path
            TweakLogStore.append("Processing \(record.fileName) -> \(path)")
            
            guard FileManager.default.fileExists(atPath: path) else {
                let failure = TweakLoadFailure(
                    fileName: record.fileName,
                    message: "The Tweak file does not exist."
                )
                TweakLogStore.append("FAIL [\(record.fileName)]: \(failure.message)")
                TweakFailureAlertPresenter.enqueue(message: failure.message)
                failures.append(failure)
                continue
            }
            
            if TweakLoadedHandleStore.shared.contains(path) {
                TweakLogStore.append("SKIP/ALREADY LOADED [\(record.fileName)]")
                loaded.append(record.fileName)
                continue
            }
            
            do {
                try SigningEngine.signTweak(
                    at: fileURL,
                    hostBundleURL: hostBundleURL,
                    hostBundleIdentifier: hostBundleIdentifier
                )
                TweakLogStore.append("SIGNED [\(record.fileName)]")
            } catch {
                let message = "Tweak signing failed: \(error.localizedDescription)"
                TweakLogStore.append("FAIL [\(record.fileName)]: \(message)")
                TweakFailureAlertPresenter.enqueue(message: message)
                failures.append(
                    TweakLoadFailure(
                        fileName: record.fileName,
                        message: message
                    )
                )
                continue
            }
            
            if let failure = loadTweakBinary(at: fileURL) {
                TweakLogStore.append("DLOPEN FAIL [\(record.fileName)]: \(failure.message)")
                TweakFailureAlertPresenter.enqueue(message: failure.message)
                failures.append(failure)
            } else {
                TweakLogStore.append("DLOPEN OK [\(record.fileName)]")
                loaded.append(record.fileName)
            }
        }
        
        return TweakLoadReport(
            loaded: loaded,
            failures: failures
        )
    }
}

private enum TweakFailureAlertPresenter {
    private static var pendingMessages: [String] = []
    private static var isPresenting = false
    private static var alertWindow: UIWindow?
    private static var retryTimer: Timer?
    private static var observersInstalled = false
    
    static func enqueue(message: String) {
        DispatchQueue.main.async {
            pendingMessages.append(message)
            installObserversIfNeeded()
            startRetryTimer()
            presentNextIfNeeded()
        }
    }
    
    private static func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let names: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification,
            UIScene.didActivateNotification,
            UIWindow.didBecomeVisibleNotification
        ]
        for name in names {
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { _ in
                presentNextIfNeeded()
            }
        }
    }
    
    private static func startRetryTimer() {
        retryTimer?.invalidate()
        var ticks = 0
        retryTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { timer in
            ticks += 1
            presentNextIfNeeded()
            if (!isPresenting && pendingMessages.isEmpty) || ticks >= 25 {
                timer.invalidate()
                retryTimer = nil
            }
        }
    }
    
    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
        ?? scenes.first(where: { $0.activationState == .foregroundInactive })
        ?? scenes.first
    }
    
    private static func hostPresenterViewController(in scene: UIWindowScene) -> UIViewController? {
        var top = scene.windows
            .first(where: { $0.isKeyWindow && $0 !== alertWindow })?.rootViewController
        ?? scene.windows
            .first(where: { !$0.isHidden && $0.alpha > 0.01 && $0 !== alertWindow })?.rootViewController
        
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
    
    private static func cleanupAlertWindow() {
        alertWindow?.isHidden = true
        alertWindow?.rootViewController = nil
        alertWindow = nil
    }
    
    private static func presentNextIfNeeded() {
        guard !isPresenting, !pendingMessages.isEmpty else { return }
        guard let scene = activeScene() else { return }
        
        let message = pendingMessages.removeFirst()
        isPresenting = true
        
        let finish: () -> Void = {
            isPresenting = false
            cleanupAlertWindow()
            presentNextIfNeeded()
        }
        
        let alert = UIAlertController(
            title: "Tweak Load Failed",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Copy", style: .default) { _ in
            UIPasteboard.general.string = message
            finish()
        })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel) { _ in
            finish()
        })
        
        if let hostVC = hostPresenterViewController(in: scene) {
            hostVC.present(alert, animated: true)
            return
        }
        
        let win = UIWindow(windowScene: scene)
        win.frame = scene.coordinateSpace.bounds
        win.backgroundColor = .clear
        win.windowLevel = UIWindow.Level(
            rawValue: UIWindow.Level.alert.rawValue + CGFloat(100)
        )
        let rootVC = UIViewController()
        rootVC.view.backgroundColor = .clear
        win.rootViewController = rootVC
        win.makeKeyAndVisible()
        alertWindow = win
        
        rootVC.present(alert, animated: true)
    }
}
